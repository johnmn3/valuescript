(ns retire-embed-test
  (:require [clojure.test :refer [deftest is testing]]))

;; An atom's new value may HOLD the version it replaces — a swap fn that returns its argument inside its result:
;; `(fn [s] (assoc s :prev s))` (an undo history), `(fn [v] [v])`, `(fn [v] (conj v v))`. The retire (retire.vs, through
;; f1 $aretire) proved a replaced node absent from the new version's OWN structure by position only, and released the
;; old root and its path copy while the new value still reached them through a value. MEASURED on the shipped builder
;; (defect sweep 2, the D1 follow-up, FIXES-sf3-f22.md D1 §10), each read after ordinary allocations: `[[]]`,
;; `[1 2 3 4 []]`, `{:x 2, :prev #object[]}`. Now every node block is a candidate whenever a new value is named, and
;; rt_settle scans the new value as well as the escape mark: what either reaches stays. The scan is bounded
;; (RT_SCAN_BUDGET, 32,768 visits since ca95643a3; 8,192 before); a value past it releases nothing — the receipt reads `inconclusive`.
;;   (js/kr.retire_diff_stats old new keep) — the kernel retire with its receipt:
;;       [emitted refused-frees candidates inconclusive overflow released]
;; SINCE THE TALLY (atom-domain Phase 3 Unit B; retargeted 2026-10-21): rt_settle's scan and its budget are deleted. What a
;; new value holds is held by its own counts (tally.vs: a store holds what it stores, its edges with it), so a write frees
;; only what no holder counts — the embedded old version stays because the new value HOLDS it. The diff with a new value
;; named releases nothing itself: the superseded path is its CANDIDATES (field 2), `emitted` and `released` read 0, and
;; `inconclusive` reads 0 at every size — there is no budget to pass.

(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
;; a transient build: the K4 vector is sized past the 32,768-visit budget
(defn bigvec [n] (loop [t (transient []) i 0] (if (< i n) (recur (conj! t i) (inc i)) (persistent! t))))
(defn churn []                                   ;; reuses released blocks of every class the cases touch
  (doall (map (fn [_] (vecof 32)) (range 40)))
  (doall (map (fn [_] (zipmap (range 40) (range 40))) (range 40))))

(deftest a-new-value-that-holds-the-old-vector
  (testing "(fn [v] [v]): the new vector is shorter (the shape-change arm)"
    (let [a (atom [1 2 3])]
      (swap! a conj 4)
      (swap! a (fn [v] [v]))
      (churn)
      (is (= [[1 2 3 4]] @a))))
  (testing "(fn [v] (conj v v)): the positional arm"
    (let [a (atom [1 2 3])]
      (swap! a conj 4)
      (swap! a (fn [v] (conj v v)))
      (churn)
      (is (= [1 2 3 4 [1 2 3 4]] @a)))))

(deftest an-undo-history-survives
  (testing "one step: (assoc s :prev s)"
    (let [a (atom {:x 0})]
      (swap! a assoc :x 1)
      (swap! a (fn [s] (assoc s :prev s :x 2)))
      (churn)
      (is (= {:x 2 :prev {:x 1}} @a))))
  (testing "two steps: the whole chain reads back"
    (let [a (atom {:x 0})]
      (swap! a assoc :x 1)
      (swap! a (fn [s] (assoc s :prev s :x 2)))
      (swap! a (fn [s] (assoc s :prev s :x 3)))
      (churn)
      (let [h @a]
        (is (= {:x 3 :prev {:x 2 :prev {:x 1}}} h))
        (is (= 1 (:x (:prev (:prev h)))))
        (is (= 2 (count (:prev h)))))))
  (testing "a history kept across later writes: each step's retire keeps what the new value holds"
    (let [a (atom {:n 0})]
      (dotimes [i 50] (swap! a (fn [s] {:n (inc (:n s)) :prev s})))
      (dotimes [i 200] (swap! a assoc :pad i))
      (churn)
      (let [h @a]
        (is (= 50 (:n h)))
        (is (= 49 (:n (:prev h))))
        (is (= 0 (:n (loop [s h k 0] (if (< k 50) (recur (:prev s) (inc k)) s)))))))))

;; THE SCAN BUDGET is gone with the scan (Unit B): a value of ANY size names the path its write superseded — never
;; inconclusive. MEASURED on the Unit E builder: 40,010 elements (past the deleted 32,768-visit budget) [0 0 2 0 0 0], 40
;; elements [0 0 2 0 0 0] — the root and the tail either way
(deftest no-scan-budget
  (testing "a value past the old budget: its path is the candidates, conclusively"
    (let [big (bigvec 40010)
          st (js/kr.retire_diff_stats big (conj big 1) nil)]
      (is (= 0 (nth st 3)))
      (is (= 2 (nth st 2)))
      (is (= 0 (nth st 0)))
      (is (= 0 (nth st 5)))
      (is (= 40010 (count big)))
      (is (= 40009 (nth big 40009)))))
  (testing "a small value: the same — the path copy the candidates, conclusively"
    (let [v (vecof 40)
          st (js/kr.retire_diff_stats v (conj v 40) nil)]
      (is (= 0 (nth st 3)))
      (is (= 2 (nth st 2)))
      (is (= 0 (nth st 0)))
      (is (= 0 (nth st 1))))))

(deftest a-shape-change-releases-what-the-new-vector-dropped
  (testing "a pop that clones its tail: the old root and the old tail the candidates, the shared trie leaf kept"
    (let [v (vecof 40)
          p (pop v)
          st (js/kr.retire_diff_stats v p nil)]
      (is (= 2 (nth st 2)))
      (is (= 0 (nth st 0)))
      (is (= 0 (nth st 3)))
      (churn)
      (is (= (vecof 39) p))))
  (testing "a pop that moves the trie leaf to the tail: the old root and the old one-element tail"
    (let [v (vecof 33)
          p (pop v)
          st (js/kr.retire_diff_stats v p nil)]
      (is (= 2 (nth st 2)))
      (is (= 0 (nth st 0)))
      (churn)
      (is (= (vecof 32) p))))
  (testing "a tail push into a two-leaf trie: the old tail (now its third leaf) stays, the copied interior root goes"
    (let [v (vecof 96)
          w (conj v 96)
          st (js/kr.retire_diff_stats v w nil)]
      (is (= 0 (nth st 3)))
      (is (= 2 (nth st 2)))
      (is (= 0 (nth st 0)))
      (churn)
      (is (= (vecof 97) w)))))
