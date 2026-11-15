(ns retire-escape-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Atom retire and the escape mark — versions handed to user code are never retired.
;;
;; A committed swap! / reset! of a linked program retires the old version (f1 $aset → $aretire → retire.vs
;; retire_tree_diff_keep): the node blocks the new version no longer shares go back to the allocator, and
;; the next allocation of their size class takes them. The atom may do that only to versions nobody outside
;; the swap protocol holds. Measured with a retire that ran unconditionally: two suite files
;; went red — runtime_features_test.vs (a watch's stored `old` / `new` read back `{:x 2}` / `#object[]`) and
;; typed_array_sharing_test.vs (an `@a` held across one swap! read a count of 0). So the atom keeps an ESCAPE
;; MARK — the last version handed to user code by deref, a watch, reset!, a won compare-and-set! or `atom`
;; itself — never retires the marked version, and keeps whatever the mark reaches. Each deftest holds a
;; version by one of those routes across thousands of writes (every write's released path copy is reused by
;; the next one, so a wrongly released block WOULD be overwritten) and reads it back whole.
;;   (js/kr.retire_diff_stats old new keep) — the kernel retire with its receipt:
;;       [emitted refused-frees candidates inconclusive overflow released]
;;   SINCE THE TALLY (atom-domain Phase 3 Unit B; retargeted 2026-10-21): the escape mark is retired — a version handed to
;;   user code is kept by the scope it is handed out in (deref, a watch, reset!, a won compare-and-set!, and — Unit F — an
;;   atom's initial value) — and a diff that names a new value (or a kept version) releases nothing itself: the replaced
;;   path is its CANDIDATES (field 2), freed by the atom's committed write through the holder counts; `emitted` reads 0.
;;   (js/kr.memory_pages) — the linear memory's size in 64 KB pages

(defn table [n] (zipmap (range n) (map (fn [i] (* 10 i)) (range n))))    ;; deep enough to have subtrees
(defn table? [m n]
  (and (= n (count m))
       (every? (fn [i] (= (* 10 i) (get m i))) (range n))))
(defn churn! [a n k]                          ;; path copies only: keys and values are cached int boxes
  (dotimes [i n] (swap! a assoc (mod i k) (mod i 1000))))
(defn churned? [m n k]                        ;; what churn! left at every key
  (every? (fn [j] (= (mod (+ (* k (quot (- n 1 j) k)) j) 1000) (get m j))) (range (min n k))))
(defn pages [] (js/kr.memory_pages))

(deftest a-deref-snapshot-survives-later-swaps
  (let [a (atom (table 300))
        s @a]
    (churn! a 3000 300)
    (is (table? s 300))
    (is (churned? @a 3000 300))))

(deftest two-snapshots-both-survive
  (let [a (atom (table 300))
        s1 @a]
    (churn! a 1000 300)
    (let [s2 @a]
      (churn! a 3000 300)
      (is (table? s1 300))
      (is (churned? s2 1000 300))
      (is (churned? @a 3000 300)))))

(deftest a-watch-log-survives
  (let [a (atom {:x 0 :pad (table 64)})
        log (atom [])]
    (add-watch a :log (fn [_ _ old new] (swap! log conj [old new])))
    (dotimes [_ 300] (swap! a update :x inc))
    (remove-watch a :log)
    (dotimes [i 3000] (swap! a assoc :y (mod i 1000)))
    (let [l @log]
      (is (= 300 (count l)))
      (is (every? (fn [i]
                    (let [o (nth (nth l i) 0)
                          n (nth (nth l i) 1)]
                      ;; the later writes add :y, so a logged version read through a reused block shows it
                      (and (= 2 (count o)) (= 2 (count n)) (nil? (:y n))
                           (= i (:x o)) (= (inc i) (:x n)) (table? (:pad o) 64) (table? (:pad n) 64))))
                  (range 300))))
    (is (= 300 (:x @a)))))

;; a watch may write its own atom: the inner write's version is handed to the watch too, and the outer
;; write must not leave an OLDER version as the mark (it would let the next write release the newer one)
(deftest a-watch-that-writes-its-own-atom
  (let [a (atom {:n 0 :pad (table 64)})
        log (atom [])]
    (add-watch a :even (fn [_ r _ new]
                         (swap! log conj new)
                         (when (odd? (:n new)) (swap! r update :n inc))))
    (dotimes [_ 100] (swap! a update :n inc))
    (remove-watch a :even)
    (dotimes [i 3000] (swap! a assoc :y (mod i 1000)))
    ;; a released root block is taken by a LATER version, whose :n and :pad are the same — only the
    ;; :y key tells them apart, so every logged version must have exactly its two keys
    (let [l @log]
      (is (= 200 (count l)))
      (is (every? (fn [i] (let [v (nth l i)]
                            (and (= 2 (count v)) (nil? (:y v)) (= (inc i) (:n v)) (table? (:pad v) 64))))
                  (range 200))))
    (is (= 200 (:n @a)))))

;; a watch that keeps `new` and then throws: the write's retire never runs, so the version must already be
;; the mark when the watches are called
(deftest a-watch-that-throws-after-keeping-new
  (let [a (atom {:n 0 :pad (table 64)})
        kept (atom nil)]
    (add-watch a :boom (fn [_ _ _ new] (reset! kept new) (throw (ex-info "boom" {}))))
    (is (= :caught (try (swap! a update :n inc) (catch Exception e :caught))))
    (remove-watch a :boom)
    (dotimes [i 3000] (swap! a assoc :y (mod i 1000)))
    (let [v @kept]
      (is (= 2 (count v)))
      (is (nil? (:y v)))
      (is (= 1 (:n v)))
      (is (table? (:pad v) 64)))))

(deftest a-reset-value-survives
  (let [m (table 300)
        a (atom {})]
    (reset! a m)
    (churn! a 3000 300)
    (is (table? m 300))
    (is (churned? @a 3000 300))))

(deftest the-initial-value-survives
  (let [m (table 300)
        a (atom m)]
    (churn! a 3000 300)
    (is (table? m 300))))

(deftest a-compare-and-set-value-survives
  (let [m (table 300)
        a (atom {})]
    (is (compare-and-set! a @a m))
    (churn! a 3000 300)
    (is (table? m 300))))

;; MEASURED (a scratch cut of the work, probes p11 / p12): one path copy of this 300-entry map is ~14 KB
;; (2,000 `assoc`s on a local, the results dropped, claimed 432 pages) — 20,000 unreleased would claim ~4,500
;; pages. What 20,000 swaps behind the snapshot DO claim, 48-64 pages, is not the tree: a scalar atom's
;; `(swap! a inc)`, which has no tree to retire, claimed 48 per 20,000 (the loop's and the values' own boxes
;; past the 4,096-entry box cache). So the bound is 160 pages: a retire that kept its path copies would miss
;; it by a factor of ~28.
(deftest memory-stays-flat-behind-an-old-snapshot
  (testing "20,000 path copies with a 300-entry snapshot held: released and reused"
    (let [a (atom (table 300))
          s @a]
      (churn! a 2000 300)
      (let [p0 (pages)]
        (churn! a 20000 300)
        (println "  memory pages before / after 20,000 swaps behind a snapshot:" p0 (pages))
        (is (< (- (pages) p0) 160)))
      (is (table? s 300))
      (is (churned? @a 20000 300)))))

(deftest the-kernel-keeps-what-the-mark-reaches
  (testing "kept version = the old one: every candidate is reached, nothing is released"
    (let [m1 (table 300)
          m2 (assoc m1 7 :changed)
          st (js/kr.retire_diff_stats m1 m2 m1)]
      (is (= 0 (nth st 0)))
      (is (pos? (nth st 2)))
      (is (= 0 (nth st 3)))
      (is (table? m1 300))
      (is (= :changed (get m2 7)))))
  (testing "an unrelated kept version: the replaced path is the write's candidates (the counts free it), no free refused"
    (let [m1 (table 300)
          m2 (assoc m1 7 :changed)
          st (js/kr.retire_diff_stats m1 m2 (table 5))]
      (is (pos? (nth st 2)))
      (is (= 0 (nth st 0)))
      (is (= 0 (nth st 1)))
      (is (= 0 (nth st 3)))
      (is (= :changed (get m2 7)))
      (is (= 300 (count m2)))
      (is (= 2500 (get m2 250))))))
