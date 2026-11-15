;; vs-test-timeout: 300
;; gaps: APF-3 APF-4 · constraints: C10
;;
;; C10, the hostless half: the two speedup programs answer the same values as their serial references. The ratio
;; assertions (T(serial)/T(4w) >= 2.0, T(1w) >= T(2w) >= T(4w), on a quiet box, checksums identical, spawned >= 2) live
;; in the mesh harness only — vs/wasm-threads/tests/progs/l06_pmap_speedup.vs, run.py row l06-c10-engine-speedup —
;; because they cannot pass under plain wasmtime on any host and a permanently red file in the default suite is
;; forbidden (master plan section 2 rule 5). The three first-round speedup files (pmap-cpu-bound, pmap-sync-cpu-bound,
;; par-thread-pipeline) are deleted with this file's arrival: their fixture cpu-burn is kept here, their ratios move to
;; the harness.
;;
;; On the committed builder (chain10, measured 2026-10-13 7:00 PM ET) this file is GREEN (the value half the three
;; first-round files never had); it moves to vs/test/vs/auto-parallel/ with the unit.
(ns l06-c10-engine-values-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn cpu-burn [x] (reduce + (map (fn [i] (* i x)) (range 200))))

(deftest l06-c10-speedup-programs-answer-the-same-values-hostless
  (is (= (reduce + (map cpu-burn (range 10000))) (reduce + (pmap cpu-burn (range 10000)))))
  (is (= (x>> (range 10000) (map cpu-burn) (filter odd?) (vec))
         (=>> (range 10000) (map cpu-burn) (filter odd?) (vec)))))
