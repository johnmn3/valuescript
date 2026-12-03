;; vs-test-timeout: 900
;; vs-test-tier: native
;; gap_coll_c4_sorted_enumeration_test.vs — L08 C4 (GAP-COLL-2).
;;
;; The tier: the wall-time ratio below times two walks one after the other, and on the interpreter tier promotion's
;; background native build can swap the hot functions in between them, so the ratio times the swap, not the walks.
;; MEASURED 2026-12-03 4:20–4:40 PM ET (pair 24313a5fbd12518f; cold copies of this file run by vs test --jobs 4 beside
;; the landing's other eight named tests, output kept by a VS_INTERP wrapper): interpreter tier, sorted/hash 322/167 ms
;; and 392/22 ms (FAIL, 22 ms is the native walk), 314/307 ms (pass); promotion out of reach (VS_PROMOTE=1e9) 256/211,
;; 230/211 (pass); this marker, 3 of 3 pass. Alone on the interpreter tier 287/261 (pass).
;;
;; A full enumeration of a sorted collection (seq, keys, vals, rseq) makes 0 comparator calls and walks in O(n);
;; subseq / rsubseq reach their first item in O(log n) comparator calls; the walk's wall time tracks the hash-map
;; walk.
;;
;; Mirrors: VSv1 rbtree.js:368-380 (inOrder: a recursive in-order walk, no cmp), :470-476 (sortedMapKeys /
;; sortedMapVals over inOrder); core.js:2245-2246 (pre-sorted arrays: enumeration is the array). Clojure
;; PersistentTreeMap.seq() / rseq() -> Seq.create (a stack walk, no comparator calls), KeySeq / ValSeq over it;
;; seqFrom(key, ascending) descends by doCompare (O(height)); clojure.core/subseq = seqFrom + one include test.
;;
;; Run: VS_TEST_DIR=test-xfail/collections vs test gap_coll_c4
(ns gap-coll-c4-sorted-enumeration-test
  (:require [clojure.test :refer [deftest is testing]]
            [collections-bench-harness :as bh]))

(def calls (atom 0))
(def cmp (fn [a b] (swap! calls inc) (compare a b)))

(defn ceil-log2 [n] (loop [p 1 c 0] (if (>= p n) c (recur (* 2 p) (inc c)))))

(defn calls-of [f] (reset! calls 0) (f) @calls)

(defn build-map [n]
  (persistent!
    (loop [t (transient (sorted-map-by cmp)) i 0]
      (if (< i n) (recur (assoc! t i i) (inc i)) t))))

(defn build-set [n]
  (persistent!
    (loop [t (transient (sorted-set-by cmp)) i 0]
      (if (< i n) (recur (conj! t i) (inc i)) t))))

(deftest sorted-enumeration-makes-no-comparator-calls
  (let [m (build-map 1000)
        s (build-set 1000)]
    (is (= 0 (calls-of #(doall (seq m)))) "seq of a map")
    (is (= 0 (calls-of #(doall (keys m)))) "keys")
    (is (= 0 (calls-of #(doall (vals m)))) "vals")
    (is (= 0 (calls-of #(doall (rseq m)))) "rseq of a map")
    (is (= 0 (calls-of #(doall (seq s)))) "seq of a set")
    (is (= 0 (calls-of #(doall (rseq s)))) "rseq of a set")
    (testing "the order is kept"
      (is (= (range 1000) (keys m)))
      (is (= (reverse (range 1000)) (map key (rseq m))))
      (is (= (range 1000) (vec s))))
    (testing "subseq / rsubseq reach their first item in O(log n) comparator calls"
      (let [bound (+ 2 (* 2 (ceil-log2 1000)))]
        (is (<= (calls-of #(doall (subseq m >= 990))) bound))
        (is (= (range 990 1000) (map key (subseq m >= 990))))
        (is (<= (calls-of #(doall (rsubseq m <= 9))) bound))
        (is (= [9 8 7 6 5 4 3 2 1 0] (map key (rsubseq m <= 9))))))))

(deftest sorted-enumeration-wall-time-tracks-the-hash-walk
  (let [n 2000
        sm (reduce (fn [m i] (assoc m i i)) (sorted-map) (range n))
        hm (reduce (fn [m i] (assoc m i i)) (hash-map) (range n))
        t-sorted (bh/bench-median-ms 3 (fn [] (doall (seq sm))))
        t-hash (bh/bench-median-ms 3 (fn [] (doall (seq hm))))
        r (bh/ratio-report "GAP-COLL-2  seq sorted/hash" t-sorted t-hash)]
    (is (= n (count sm)))
    (is (<= r 1.5) "baseline 2.06 (two merge sorts a seq)")))
