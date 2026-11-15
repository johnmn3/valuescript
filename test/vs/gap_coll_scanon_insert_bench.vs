;; vs-test-timeout: 900
;; gap_coll_scanon_insert_bench.vs — GAP-COLL-3 insert benchmark
;; (docs/test-plans/collections-test-plan.md §3): scanon does an O(n) full-key
;; scan on mixed-number sorted maps per insert (program_runtime.vs:16187-16219,
;; called from the insert path at 20920, 20930, 21188). A number absent under
;; its own hash key falls into scanon, which decodes every stored key and
;; compares (ncmp) until one compares 0 — so each insert pays O(n) before the
;; O(log n) HAMT write, and total build is O(n^2). VSv1's red-black tree
;; compared numbers with the comparator: O(log n), no scan.
;;
;; Metric: per-insert time ratio (2k / 500). Baseline today: ~4 expected (O(n)
;; scan per insert). Target (fixed): <= 2.
;;
;; DEVIATION from the plan (n in {20k, 80k}, 2,000 inserts): two hard memory
;; ceilings, both measured 2026-10-11 —
;;   (a) sorted-map construction OOMs the 2 GiB slab past ~40-80k entries
;;       (retained garbage per assoc; see gap_coll_enum_bench.vs);
;;   (b) worse, scanon itself RETAINS ~2 KB per stored key per call (the
;;       hm_keys vector and the k7_fromkey decodes are never freed), so each
;;       insert leaks O(n). The plan's 2,000-insert batches are un-runnable at
;;       any interesting n — a new, severe finding in its own right.
;; Hence n in {500, 2000} (same 4x size ratio) and 25 inserts per run. This
;; file holds ONLY the insert benchmark: the absent-read benchmark is
;; gap_coll_scanon_read_bench.vs (the two do not fit in one process).
(ns gap-coll-scanon-insert-bench
  (:require [clojure.test :refer [deftest is testing]]
            [collections-bench-harness :as bh]))

(defn mixed-number-sorted-map
  "n Long keys plus one Double key. The Double sets the 0x80 scan-guard flag, so
   absent Long inserts fall into scanon's full-key scan.
   Built via transients: a persistent reduce/assoc keeps every intermediate root
   alive (the slab frees only what an atom's write replaces) and OOMs."
  [n]
  (persistent! (assoc! (reduce (fn [t i] (assoc! t i i))
                              (transient (sorted-map)) (range n))
                      0.5 :double)))

(deftest scanon-insert-scales
  (let [n1 500 n2 2000 cnt 25]
    (println "\nbuilding mixed-number sorted maps (not timed) ...")
    (let [m1 (mixed-number-sorted-map n1)
          m2 (mixed-number-sorted-map n2)]
      (testing "fixtures"
        (is (= (inc n1) (count m1)))
        (is (= (inc n2) (count m2))))
      ;; insert cnt fresh Long keys; each insert scanons on the absent key.
      ;; Each run transients the pristine base map, so every run inserts into
      ;; the same starting map and the base is never mutated. cnt is small
      ;; (see header): each insert retains O(n) scan garbage.
      (let [t1 (bh/bench-median-ms 3 (fn [] (persistent! (reduce (fn [t i] (assoc! t i i))
                                                                (transient m1) (range n1 (+ n1 cnt))))))
            t2 (bh/bench-median-ms 3 (fn [] (persistent! (reduce (fn [t i] (assoc! t i i))
                                                                (transient m2) (range n2 (+ n2 cnt))))))]
        (bh/ratio-report "GAP-COLL-3  insert-batch 2k/500" t2 t1)
        (is (pos? t2))))))
