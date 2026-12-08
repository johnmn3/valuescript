;; gaps: GAP-COLL-1 · constraints: L08/C3
;; vs-test-timeout: 900
;; gap_coll_c3_comparator_miss_cost_test.vs — L08 C3 (GAP-COLL-1's price).
;;
;; A comparator-equal lookup on a custom-comparator collection costs O(log n) comparator calls and is
;; allocation-free: the live-block growth is the hash-map control's over the same loop, and the per-miss wall time
;; at n = 10,000 is within 2.0x of n = 1,000.
;;
;; Mirrors: VSv1 rbtree.js:355-365 (lookupNode: one cmp per level of a balanced tree) and core.js:2252-2282
;; (_sortedInsertIdx: binary search, O(log n) cmp calls); Clojure PersistentTreeMap.entryAt (O(height) doCompare
;; calls; a red-black tree's height is at most 2*log2(n+1)). The audit's new defect #1 (an O(n) hm_keys scan that
;; leaks per absent-key op) is the price this constraint removes.
;;
;; Fixtures are built through transients and `loop` (not `reduce`): see gap_coll_c1_comparator_rows_test.vs
;; reduce-accumulates-a-comparator-sorted-map for the reduce-over-comparator-accumulator defect.
;; Counting comparators are (fn [a b] (swap! calls inc) ...) over an atom; live blocks are
;; (reduce + (subvec (js/kr.alloc_class_audit) 0 15)); wall times are System/nanoTime medians of 3 runs, the
;; subject timed before its control in the same process.
;;
;; Run: VS_TEST_DIR=test/xfail/collections vs test gap_coll_c3
(ns gap-coll-c3-comparator-miss-cost-test
  (:require [clojure.test :refer [deftest is testing]]
            [collections-bench-harness :as bh]))

(def calls (atom 0))
(def cmp10 (fn [a b] (swap! calls inc) (compare (quot a 10) (quot b 10))))

(defn ceil-log2 [n] (loop [p 1 c 0] (if (>= p n) c (recur (* 2 p) (inc c)))))

(defn live [] (reduce + (subvec (js/kr.alloc_class_audit) 0 15)))

;; keys 0, 10, ... 10(n-1) -> i, ordered by cmp10 (the tens digit)
(defn build10 [n]
  (persistent!
    (loop [t (transient (sorted-map-by cmp10)) i 0]
      (if (< i n) (recur (assoc! t (* 10 i) i) (inc i)) t))))

(defn build-by-compare [n]
  (persistent!
    (loop [t (transient (sorted-map-by (fn [a b] (compare a b)))) i 0]
      (if (< i n) (recur (assoc! t i i) (inc i)) t))))

(defn calls-of [f] (reset! calls 0) (f) @calls)

(defn probe-bound [m n]
  (let [bound (+ 2 (* 2 (ceil-log2 n)))]
    (doseq [j (range 100)]
      (let [hit (+ (* 10 j) 5)
            absent (+ (* 10 n) (* 10 j))]
        (is (= j (get m hit)) "a comparator-equal probe finds the entry")
        (is (<= (calls-of #(get m hit)) bound) "get, comparator-equal")
        (is (<= (calls-of #(contains? m hit)) bound) "contains?, comparator-equal")
        (is (<= (calls-of #(find m hit)) bound) "find, comparator-equal")
        (is (nil? (get m absent)) "an absent probe answers nil")
        (is (<= (calls-of #(get m absent)) bound) "get, absent")
        (is (<= (calls-of #(contains? m absent)) bound) "contains?, absent")))))

(deftest comparator-equal-miss-makes-log-n-comparator-calls
  (testing "n = 1000"
    (probe-bound (build10 1000) 1000))
  (testing "n = 10000"
    (probe-bound (build10 10000) 10000)))

(deftest comparator-miss-is-allocation-free-and-scales-as-the-hash-miss
  (let [s1 (build-by-compare 1000)
        s2 (build-by-compare 10000)
        h2 (reduce (fn [m i] (assoc m i i)) {} (range 10000))
        loop-of (fn [m n] (fn [] (dotimes [i 1000] (get m (+ n i)))))
        delta (fn [f] (let [l0 (live)] (f) (- (live) l0)))
        d-s1 (delta (loop-of s1 1000))
        d-s2 (delta (loop-of s2 10000))
        d-h2 (delta (loop-of h2 10000))
        t-s1 (bh/bench-median-ms 3 (loop-of s1 1000))
        t-s2 (bh/bench-median-ms 3 (loop-of s2 10000))
        t-h2 (bh/bench-median-ms 3 (loop-of h2 10000))]
    (println "C3 live-block deltas: s1" d-s1 "s2" d-s2 "h2" d-h2 "; ms: s1" t-s1 "s2" t-s2 "h2" t-h2)
    (is (= 0 (- d-s2 d-h2)) "the sorted misses retain exactly what the hash misses retain")
    (is (= 0 (- d-s1 d-h2)) "and at n = 1000")
    (is (<= (/ t-s2 t-s1) 2.0) "per-miss time at 10k against 1k: O(log n) predicts <= 1.4, O(n) predicts ~10")
    (is (<= t-s2 (* 50 t-h2)) "an absolute cap against the hash control: ~27 comparator calls a miss")))
