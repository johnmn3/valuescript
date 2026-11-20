;; vs-test-timeout: 300
;; alloc_fl_pop_unarmed_remark_test.vs — b1 PLANS.md Unit 1 validation, "fl_pop unarmed re-mark" (Area 4 O1(c); written
;; 2026-11-05, not run).
;;
;; alloc.vs fl_pop pops a freed offset off the class's out-of-band free list (EH1) and RE-MARKS its bitmap bit
;; (bitmap_mark_plain) — the bit fl_push's caller cleared. O1(c) guards the debug trace at that site with the W7DBG_EN
;; load and hoists the re-mark out of the trace's arguments, so it runs armed or not. A lost re-mark is silent while the
;; trace is armed (the armed path always re-marked) and fatal unarmed: the popped block reads FREE while live, so the
;; owned-page bitmap search hands it out a second time. The trace is unarmed by default, so a plain program run is the
;; unarmed check. The rows: free many small blocks (their offsets pushed), flush, allocate as many again (popped) and keep
;; them all; every kept block must read allocated (rt-kstat-block-free 0), no two kept handles may be equal, and the kept
;; values must read whole after further allocation (a block handed out twice would be overwritten).
;;
;; Run: vs test alloc_fl_pop_unarmed_remark
(ns alloc-fl-pop-unarmed-remark-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- settle! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))

;; n small blocks made and dropped (each a 2-element vector), then the queue flushed: their offsets reach the free lists
(defn- free-many [n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (vector i (inc i))))) acc))
  (settle!))

;; n small blocks made and KEPT
(defn- keep-many [n s]
  (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out (vector (+ s i) (+ s i 1)))) out)))

(defn- allocated? [v] (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v))))

(defn- whole? [ks s]
  (loop [i 0] (if (< i (count ks)) (if (= [(+ s i) (+ s i 1)] (nth ks i)) (recur (inc i)) false) true)))

(deftest a-popped-blocks-read-allocated-and-distinct
  (testing "after 20,000 frees, 5,000 kept blocks: every one reads allocated, all 5,000 handles distinct"
    (free-many 20000)
    (let [ks (keep-many 5000 0)
          addrs (mapv vs.core/rt-addr ks)]
      (is (= 5000 (count ks)))
      (is (every? allocated? ks))
      (is (= 5000 (count (set addrs))) "two kept blocks share an address")
      (is (whole? ks 0)))))

(deftest b-kept-blocks-survive-the-next-pops
  (testing "kept blocks, then another free / pop round of the same class: the first set reads whole and allocated, and no
            handle of the second set equals one of the first"
    (free-many 10000)
    (let [k1 (keep-many 3000 0)]
      (free-many 10000)
      (let [k2 (keep-many 3000 100000)
            a1 (set (map vs.core/rt-addr k1))
            a2 (set (map vs.core/rt-addr k2))]
        (is (whole? k1 0))
        (is (whole? k2 100000))
        (is (every? allocated? k1))
        (is (every? allocated? k2))
        (is (= 3000 (count a1) (count a2)))
        (is (empty? (filter (fn [x] (contains? a1 x)) a2)) "a block of the second set was handed out while the first set held it")))))
