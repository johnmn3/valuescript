;; gaps: GAP-COLL-3 · constraints: L08/C5
;; vs-test-timeout: 900
;; gap_coll_c5_mixed_number_test.vs — L08 C5 (GAP-COLL-3).
;;
;; On a sorted collection whose keys mix number classes (a Long root holding a Double, flag 0x80), an absent-key
;; read and a fresh-key insert each cost O(log n) and retain no blocks beyond what the hash-map control retains; a
;; number keyed under another class is found by `compare`.
;;
;; Mirrors: VSv1 rbtree.js:355-365 (the tree compares numbers with the comparator; (get (sorted-map 1 :a) 1.0) is a
;; tree walk, gap text collections.md §3 "no such cliff (O(log n) uniformly)"); Clojure (get (sorted-map 1 :a) 1.0)
;; => :a, (contains? (sorted-set 1) 1.0) => true (Numbers.compare). The re-check's statement of the gap: the
;; per-op O(n) full-key scan (time) on mixed-number sorted roots, and n leaves + n decodes + the vector per call
;; leak.
;;
;; Fixture: n Long keys through a transient plus 0.5 (which sets the root's mixed-number flag), as the first-round
;; benches built it.
;;
;; Run: VS_TEST_DIR=test/xfail/collections vs test gap_coll_c5
(ns gap-coll-c5-mixed-number-test
  (:require [clojure.test :refer [deftest is testing]]
            [collections-bench-harness :as bh]))

(defn live [] (reduce + (subvec (js/kr.alloc_class_audit) 0 15)))

(defn mixed [n]
  (persistent!
    (assoc! (reduce (fn [t i] (assoc! t i i)) (transient (sorted-map)) (range n)) 0.5 :double)))

(defn delta [f] (let [l0 (live)] (f) (- (live) l0)))

(deftest mixed-number-absent-read-is-log-n-and-leak-free
  (let [m1 (mixed 500)
        m2 (mixed 2000)
        h2 (reduce (fn [m i] (assoc m i i)) {} (range 2000))
        reads (fn [m n] (fn [] (dotimes [i 25] (get m (+ n i)))))
        d-m1 (delta (reads m1 500))
        d-m2 (delta (reads m2 2000))
        d-h2 (delta (reads h2 2000))
        t-m1 (bh/bench-median-ms 3 (reads m1 500))
        t-m2 (bh/bench-median-ms 3 (reads m2 2000))]
    (is (= 7 (get m2 7.0)) "a Double probe finds the Long key by compare")
    (is (= [7 7] (find m2 7.0)) "the stored key is kept")
    (is (= 0 (- d-m2 d-h2)) "no block retained beyond the hash control's")
    (is (<= (/ t-m2 t-m1) 2.0) "baseline 4.68 (O(n)); O(log n) predicts <= 1.2")))

(deftest mixed-number-insert-is-log-n-and-leak-free
  (let [m1 (mixed 500)
        m2 (mixed 2000)
        ins (fn [m n]
              (let [l0 (live) t0 (System/nanoTime)
                    r (persistent! (reduce (fn [t i] (assoc! t i i)) (transient m) (range n (+ n 25))))]
                [r (/ (- (System/nanoTime) t0) 1000000.0) (- (live) l0)]))
        [r1 t-m1 d-m1] (ins m1 500)
        [r2 t-m2 d-m2] (ins m2 2000)]
    (is (= 526 (count r1)))
    (is (= 2026 (count r2)))
    (is (<= (/ t-m2 t-m1) 2.0) "baseline 4.28 (O(n))")
    (is (<= (/ d-m2 d-m1) 1.5) "the blocks a batch retains must not grow with n; baseline 3.91")
    (is (= (vec (range 2025)) (filterv integer? (keys r2))) "order kept across the Double")))
