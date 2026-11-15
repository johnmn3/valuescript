(ns retire-vector-test
  (:require [clojure.test :refer [deftest is testing]]))

;; An atom-held VECTOR refilled many times reuses its blocks, and the retire never releases a leaf the new
;; version still holds (D1-suspected, FIXES-sf3-f22.md §"Defect sweep (2026-10-04) — D1-suspected").
;;
;; A linked program frees memory in two places only: the kernel's per-call staging blocks, released by the
;; function that made them (hm_assoc_off, vec_nth_off), and an atom's committed
;; write, whose retire (retire.vs, through f1 $aretire) releases the node blocks of the replaced version the new
;; version does not share. Three defects measured on one refill loop (60 conj-swaps into an atom, then
;; `(reset! a [])`, 2,000 times — 49.7 KiB a round before, 12.3 after the first two, on a diagnostic copy):
;;   * vec_conj_off (vec.vs) staged the element's 256-B ExtCID in a class-6 block and never released it:
;;     288 B per persistent conj, in every program;
;;   * rt_vec_diff (retire.vs) treated a new vector with a shorter tail as a tail PUSH and released only the
;;     old root — so a vector replaced by `[]` kept its tail leaf and trie leaves forever (2 x 10,240 B here);
;;   * the same walker paired the old trie with the new one positionally after a `pop` that pulls the last
;;     trie leaf back as the new tail, and released that leaf: the atom's own value read nil at index 31.
;;   (js/kr.retire_diff_stats old new keep) — the kernel retire with its receipt:
;;       [emitted refused-frees candidates inconclusive overflow released]
;;   THE RECEIPT SINCE THE TALLY (atom-domain Phase 3 Unit B; retargeted 2026-10-21, Unit E): the positional diff still
;;   names the blocks a write superseded, but with a new value (or a kept version) named it releases none of them itself —
;;   each is a CANDIDATE (field 2), freed by the atom's committed write through the holder counts (tally.vs: the new
;;   version holds what it shares, the old one's drop frees the rest, the flush frees it). So the path a law below names
;;   is the candidate count, `emitted` and `released` read 0, and `inconclusive` (the deleted scan's) reads 0. What a
;;   kept version shares is kept by its own count, read back whole after a churn.
;;   (js/kr.memory_pages) — the linear memory's size in 64 KB pages

(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
(defn pages [] (js/kr.memory_pages))
(defn churn [] (doall (map (fn [_] (vecof 32)) (range 40))))   ;; class-14 leaves: what a released leaf becomes
;; a core fn read as a value was a fresh fn object each read (~166 B, measured) until the D1 follow-up made it one
;; block a name (program-runtime.wat $fnval); the bound below was measured with the var, which stays
(def cj conj)
(defn refill! [a rounds n]
  (dotimes [_ rounds]
    (reset! a [])
    (dotimes [j n] (swap! a cj j))))

(deftest refilling-an-atom-vector-reuses-its-blocks
  (testing "2,000 refills of 60: the conj staging, the swaps' path copies and each emptied vector released"
    (let [a (atom [])]
      (refill! a 200 60)
      (let [p0 (pages)]
        (refill! a 2000 60)
        (println "  memory pages before / after 2,000 refills of 60:" p0 (pages))
        (is (< (- (pages) p0) 200)))
      (is (= (vec (range 60)) @a)))))

(deftest an-emptied-vector-releases-its-nodes
  (testing "a 60-element vector replaced by []: its root, tail leaf and trie leaf are the write's candidates"
    (let [st (js/kr.retire_diff_stats (vecof 60) [] nil)]
      (is (= 3 (nth st 2)))
      (is (= 0 (nth st 0)))
      (is (= 0 (nth st 1)))
      (is (= 0 (nth st 3)))))
  (testing "a kept version that shares the trie leaf keeps it: by its own count, read back whole after a churn"
    (let [s (vecof 40)
          v (loop [v s i 40] (if (< i 60) (recur (conj v i) (inc i)) v))
          st (js/kr.retire_diff_stats v [] s)]
      (is (= 3 (nth st 2)))
      (is (= 0 (nth st 0)))
      (is (= 0 (nth st 3)))
      (churn)
      (is (= (vec (range 40)) s)))))

(deftest a-deref-snapshot-survives-an-emptying-reset
  (let [a (atom [])]
    (dotimes [i 40] (swap! a cj i))
    (let [s @a]
      (dotimes [i 20] (swap! a cj (+ 40 i)))
      (reset! a [])
      (refill! a 50 60)
      (churn)
      (is (= (vec (range 40)) s))
      (is (= (vec (range 60)) @a)))))

(deftest pop-keeps-the-leaf-it-moves-to-the-tail
  (testing "33 elements, a one-leaf trie: pop makes the trie leaf the tail"
    (let [a (atom [])]
      (dotimes [i 33] (swap! a cj i))
      (swap! a pop)
      (churn)
      (is (= (vec (range 32)) @a))))
  (testing "97 elements, a three-leaf trie: pop takes the last leaf back as the tail"
    (let [a (atom [])]
      (dotimes [i 97] (swap! a cj i))
      (swap! a pop)
      (churn)
      (is (= (vec (range 96)) @a))))
  ;; the D1 follow-up: a shape change nominates the old tail and the old trie's right edge beside the root, and the
  ;; scan of the new vector keeps the leaf the pop moved — so the dead one-element tail goes too (was: the root only)
  (testing "the receipt of a pop that moves a leaf: the old root and the old one-element tail its candidates, never the leaf"
    (let [v (vecof 33)
          p (pop v)
          st (js/kr.retire_diff_stats v p nil)]
      (is (= 2 (nth st 2)))
      (is (= 0 (nth st 0)))
      (is (= 0 (nth st 3)))
      (churn)
      (is (= (vec (range 32)) p)))))
