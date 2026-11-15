;; vs-test-timeout: 120
;; gap_coll_k2_retire_sorted_index_test.vs — L08 follow-up K2 (the retire walker learns the sorted shapes).
;;
;; A sorted root carries an 'scmp' comparator box in its metadata slot [tag meta cmp idx] and, under it, the ordered index —
;; 'sidx' nodes [tag left right key size] (program_runtime.vs scmp_mk / sx_node; L08 unit 2). retire.vs rt_scan_value gave up on the
;; box (not a root tag, not a leaf scalar), so EVERY retire of an atom holding a sorted root was inconclusive — nothing released —
;; and the index nodes a write replaced were never released at all. The kernel's walkers now read both shapes: the scan marks the
;; box and the nodes (and reads a capture-free comparator closure — a core fn such as `compare` is clo0(name), capc 0 — as a leaf),
;; the positional diff releases the old box and the index nodes the new index does not share, and the hold ledger counts them.
;;
;; THE PROBE ("To L04"):
;;   (let [m (sorted-map-by compare 1 :a 2 :b) m2 (assoc m 3 :c)] (js/kr.retire_diff_stats m m2))
;; the inconclusive word (index 3) must read 0, and the released word (index 0) must count the index nodes the write retired:
;; the same write on a HASH map releases its root and one hamt node (2, the baseline measured below); a sorted map adds its old
;; box and at least one old index node.
;;
;; Mirrors: VSv1 retire.js's walk of an rb-tree's nodes (the index is the rb-tree's counterpart; eve/retire.js:145-158 diffs
;; through every node a collection holds); master plan §2 rule 3 (nothing retained past its use).
;;
;; WHAT THE COMMITTED BUILDER READS (2026-10-13, measured): the default `sorted-map` has no box there, so its probe reads
;; [2 0 2 0 0 2] — the hash baseline; `sorted-map-by compare` reads [0 0 2 1 0 0] — inconclusive, nothing released. This file
;; goes green on the chain, whose builder carries both the port (the box on every sorted root) and the kernel (this unit).
;; The Python probe vs/test-xfail/collections/kernel_direct_k1k2.py sees the kernel change today (hand-built shapes).
;;
;; SINCE THE ATOM-DOMAIN TALLY (2026-10-20) the diff frees nothing: what a write supersedes is its CANDIDATES word (index 2),
;; the released words (0 and 5) read 0, and the tally frees a block when its last holder lets go. Every count below reads the
;; candidates where it read a release (rewritten 2026-10-21, atom-domain Unit F, rule 13). MEASURED on the interim builder
;; 9ef6a5ed: the hash baseline 2, `sorted-map-by compare` 5, conclusive.
;;
;; Run: VS_TEST_DIR=test-xfail/collections vs test gap_coll_k2
(ns gap-coll-k2-retire-sorted-index-test
  (:require [clojure.test :refer [deftest is testing]]))

;; every shape reads its receipt with NO `is` between the build and the read (an `is` is two won CASes on the driver's own atoms,
;; each of which retires and sweeps), and every assertion follows it.
(deftest a-hash-map-write-is-the-baseline
  (let [m (hash-map 1 :a 2 :b)
        m2 (assoc m 3 :c)
        st (js/kr.retire_diff_stats m m2)]
    (is (= [0 2] [(nth st 0) (nth st 2)]) "root + one hamt node superseded; the diff frees nothing")
    (is (= 0 (nth st 3)) "conclusive")))

(deftest the-plans-probe-reads-conclusive-and-counts-the-index
  (let [h (hash-map 1 :a 2 :b)
        hs (js/kr.retire_diff_stats h (assoc h 3 :c))
        m (sorted-map-by compare 1 :a 2 :b)
        m2 (assoc m 3 :c)
        st (js/kr.retire_diff_stats m m2)]
    (is (= 0 (nth st 3)) "the scan reads the box and the index: inconclusive 0 (was 1: the box is no root tag, no leaf scalar)")
    (is (>= (nth st 2) (+ (nth hs 2) 2)) "superseded: the hash baseline + the old box + at least one old index node")
    (is (= [0 0] [(nth st 0) (nth st 5)]) "the diff frees nothing: the tally frees what the write superseded")
    (is (= 0 (nth st 4)) "no candidate-table overflow")))

(deftest the-default-comparator-variant
  (let [h (hash-map 1 :a 2 :b)
        hs (js/kr.retire_diff_stats h (assoc h 3 :c))
        m (sorted-map 1 :a 2 :b)
        m2 (assoc m 3 :c)
        st (js/kr.retire_diff_stats m m2)]
    (is (= 0 (nth st 3)) "a default-comparator sorted root carries a box too (comparator 0): conclusive")
    (is (>= (nth st 2) (+ (nth hs 2) 2)) "superseded: the hash baseline + the old box + at least one old index node")
    (is (= [0 0] [(nth st 0) (nth st 5)]) "the diff frees nothing")))

(deftest a-set-write-releases-its-index-too
  (let [s (sorted-set 1 2)
        s2 (conj s 3)
        st (js/kr.retire_diff_stats s s2)]
    (is (= 0 (nth st 3)) "conclusive")
    (is (>= (nth st 2) 4) "root + node + the old box + an old index node superseded")))

(deftest a-write-that-changes-no-count-keeps-the-box
  ;; a value replaced under an existing key: the write carries the box (and so the index) unchanged — nothing of it is retired
  (let [m (sorted-map 1 :a 2 :b 3 :c)
        h (hash-map 1 :a 2 :b 3 :c)
        hs (js/kr.retire_diff_stats h (assoc h 2 :z))
        m2 (assoc m 2 :z)
        st (js/kr.retire_diff_stats m m2)]
    (is (= 0 (nth st 3)) "conclusive")
    (is (<= (nth hs 2) (nth st 2) (+ (nth hs 2) 1)) "superseded like the hash map's: root + node (+ at most a re-made box); the index is not")))

(deftest a-bigger-index-shares-its-untouched-subtrees
  ;; 200 keys: a write path-copies O(log n) index nodes; the released count stays near the hash map's plus the path — not 200
  (let [ks (range 200)
        m (into (sorted-map) (map (fn [k] [k k]) ks))
        h (into (hash-map) (map (fn [k] [k k]) ks))
        hs (js/kr.retire_diff_stats h (assoc h 1000 1))
        m2 (assoc m 1000 1)
        st (js/kr.retire_diff_stats m m2)]
    (is (= 0 (nth st 3)) "conclusive")
    (is (<= (nth st 2) (+ (nth hs 2) 1 20)) "the hash baseline + the box + a path of at most 20 index nodes")
    (is (>= (nth st 2) (+ (nth hs 2) 2)) "and at least the box and the replaced root")))
