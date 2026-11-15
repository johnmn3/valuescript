;; vs-test-timeout: 600
;; gap_coll_enum_bench.vs — GAP-COLL-2 benchmark
;; (docs/test-plans/collections-test-plan.md §2): sorted enumeration is O(n log n)
;; per call (HAMT enum + merge sort via sort_vec/msort, program_runtime.vs
;; 16114-16142, called from sorted_enum 16402-16416 and setseq 15774-15778) vs
;; VSv1's O(n) in-order red-black walk.
;;
;; Reports the "before" ratio R = median(seq sorted-map) / median(seq hash-map);
;; the hash-map enum is the O(n) control on the same box.
;;
;; DEVIATION from the plan (n=160,000): a sorted map cannot be built past
;; ~40-80k entries in one process — construction OOMs the 2 GiB slab (measured
;; 2026-10-11: transient build 40k ok / 80k OOM; atom+swap! 40k ok / 160k OOM;
;; per-assoc time is ~O(1) at ~0.5ms, so this is retained garbage per assoc, a
;; new finding, not a slow op). And nothing realized is reclaimed within a
;; process (core.vs, THE UNBOUNDED GENERATORS comment): every range cell and
;; every realized seq cell stays resident, so the benchmark is budgeted tightly:
;; n=2,000, the order check runs on a separate 100-entry map, and the
;; heavyweight subject (sorted) is built and timed before the hash control
;; exists. The plan's absolute thresholds (baseline R>=5, target R<=2 at 160k)
;; do not transfer; the measured R below is the before-number the fix is
;; compared against.
;;
;; Run order: re-run after the GAP-COLL-1 fix — the fix must not change
;; enumeration order, which the assertions below pin.
(ns gap-coll-enum-bench
  (:require [clojure.test :refer [deftest is testing]]
            [collections-bench-harness :as bh]))

;; NOTE: built via transients. A persistent reduce/assoc keeps every intermediate
;; root alive — the slab frees only what an atom's write replaces
;; (vs/docs/architecture.md, Memory) — and OOMs far earlier.
(defn build-long-map [n ctor]
  (persistent! (reduce (fn [t i] (assoc! t i i)) (transient (ctor)) (range n))))

(deftest sorted-enumeration-enum-cost
  (let [n 2000]
    ;; The sorted map is built AND timed before the hash map exists: the slab
    ;; budget is tightest here, so the heavyweight subject goes first.
    (println (str "\nbuilding " n "-entry sorted map (not timed) ..."))
    (let [sm (build-long-map n sorted-map)]
      (testing "subject fixture"
        (is (= n (count sm))))
      ;; Enumeration order is pinned on a 100-entry map: order-correctness does
      ;; not need the full n, and a full-n order seq would eat slab the timed
      ;; runs need. (Sampled first/last: = over whole seqs and (vec (map key
      ;; ...)) trap in the take/filter machinery on this build.)
      (testing "enumeration order is comparator-correct (the ratio's dependency)"
        (let [s (doall (seq (build-long-map 100 sorted-map)))]
          (is (= [0 0] (first s)))
          (is (= [99 99] (last s)))))
      (println "timing sorted seq ...")
      (let [t-sorted (bh/bench-median-ms 3 (fn [] (doall (seq sm))))]
        (println (str "building " n "-entry hash map (not timed) ..."))
        (let [hm (build-long-map n hash-map)]
          (testing "control fixture"
            (is (= n (count hm))))
          (println "timing hash seq ...")
          (let [t-hash (bh/bench-median-ms 3 (fn [] (doall (seq hm))))]
            (bh/ratio-report "GAP-COLL-2  seq sorted-map / seq hash-map" t-sorted t-hash)
            (is (pos? t-sorted))))))))
