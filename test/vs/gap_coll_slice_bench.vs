;; vs-test-timeout: 600
;; gap_coll_slice_bench.vs — P-COLL-2 (docs/test-plans/collections-test-plan.md
;; §5): vec_slice is O(log n) — "beats VSv1's O(n)" (gap doc §11). vec_slice
;; (vec.vs:1939-...) walks the 32-way trie (vec_slice_right/vec_slice_left,
;; vec.vs:1777/1831); a whole-range slice shares the root allocation-free.
;;
;; Metric: median slice-time ratio (800k / 100k) for a fixed-size, fixed-position
;; subvec. O(log n) => <= 2; VSv1's O(n) slice would show ~8.
;;
;; STATUS: passes today; locks in the sublinear claim. If the ratio ever climbs
;; toward 8, vec_slice has regressed to linear.
(ns gap-coll-slice-bench
  (:require [clojure.test :refer [deftest is testing]]
            [collections-bench-harness :as bh]))

(deftest vec-slice-scales-sublinear
  (println "\nbuilding vectors (not timed) ...")
  (let [v100 (vec (range 100000))
        v800 (vec (range 800000))]
    (testing "fixtures"
      (is (= 8000 (count (subvec v100 1000 9000))))
      (is (= 1000 (nth (subvec v100 1000 9000) 0)))
      (is (= 8000 (count (subvec v800 1000 9000)))))
    (let [t100 (bh/bench-median-ms 3 (fn [] (subvec v100 1000 9000)))
          t800 (bh/bench-median-ms 3 (fn [] (subvec v800 1000 9000)))
          r    (bh/ratio-report "P-COLL-2  subvec 800k/100k" t800 t100)]
      (testing "sublinear slice: O(log n), not O(n)"
        (is (<= r 2.0))))))
