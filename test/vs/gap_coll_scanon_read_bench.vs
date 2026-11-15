;; vs-test-timeout: 900
;; gap_coll_scanon_read_bench.vs — GAP-COLL-3 absent-read benchmark
;; (docs/test-plans/collections-test-plan.md §3): scanon does an O(n) full-key
;; scan on mixed-number sorted maps per absent read (program_runtime.vs:
;; 16187-16219). Number keys are minted by class ($num_key keeps 1 and 1.0
;; apart, as a hash map's = does), so a number absent under its own hash key
;; falls into scanon, which decodes every stored key and compares (ncmp) until
;; one compares 0. The guard (root flag bit 0x80) limits the scan to roots
;; holding a non-Long number — this bites exactly on MIXED-number sorted maps.
;; VSv1's red-black tree compared numbers with the comparator: O(log n), no scan.
;;
;; Metric: per-get time ratio (2k / 500). Baseline today: ~2.8 (O(n) scan;
;; measured 2026-10-11: 1716.00 ms / 605.82 ms = 2.83 for 25 gets). Target
;; (fixed): <= 2, ideally ~1 (O(1) or O(log n) canonical-key lookup).
;;
;; DEVIATION from the plan (n in {20k, 80k}, 1,000 gets): two hard memory
;; ceilings, both measured 2026-10-11 —
;;   (a) sorted-map construction OOMs the 2 GiB slab past ~40-80k entries
;;       (retained garbage per assoc; see gap_coll_enum_bench.vs);
;;   (b) worse, scanon itself RETAINS ~2 KB per stored key per call (the
;;       hm_keys vector and the k7_fromkey decodes are never freed), so each
;;       absent get leaks O(n). 100 absent gets on an 8k map OOMs; 1,000 gets
;;       on a 1k map OOMs. The plan's 1,000-get batches are un-runnable at any
;;       interesting n — a new, severe finding in its own right (absent reads
;;       on mixed-number sorted maps leak).
;; Hence n in {500, 2000} (same 4x size ratio) and 25 gets per run: total
;; retained scan garbage stays inside the slab. This file holds ONLY the
;; absent-read benchmark: the insert benchmark is gap_coll_scanon_insert_bench.vs
;; (the two do not fit in one process). The OOMs above are themselves the proof
;; that the scan path runs (a bare hash-miss would be O(1) and leak nothing).
(ns gap-coll-scanon-read-bench
  (:require [clojure.test :refer [deftest is testing]]
            [collections-bench-harness :as bh]))

(defn mixed-number-sorted-map
  "n Long keys plus one Double key. The Double sets the 0x80 scan-guard flag, so
   absent Long reads fall into scanon's full-key scan.
   Built via transients: a persistent reduce/assoc keeps every intermediate root
   alive (the slab frees only what an atom's write replaces) and OOMs."
  [n]
  (persistent! (assoc! (reduce (fn [t i] (assoc! t i i))
                              (transient (sorted-map)) (range n))
                      0.5 :double)))

(deftest scanon-absent-read-scales
  (let [n1 500 n2 2000 gets 25]
    (println "\nbuilding mixed-number sorted maps (not timed) ...")
    (let [m1 (mixed-number-sorted-map n1)
          m2 (mixed-number-sorted-map n2)]
      (testing "fixtures"
        (is (= (inc n1) (count m1)))
        (is (= (inc n2) (count m2))))
      ;; gets-per-run is small (see header): each absent get retains O(n).
      (let [t1 (bh/bench-median-ms 3 (fn [] (dotimes [i gets] (get m1 (+ n1 i)))))
            t2 (bh/bench-median-ms 3 (fn [] (dotimes [i gets] (get m2 (+ n2 i)))))]
        (bh/ratio-report "GAP-COLL-3  absent-get 2k/500" t2 t1)
        (is (pos? t2))))))
