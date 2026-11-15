;; gaps: APF-8 · constraints: C7
;;
;; C7: (available-processors) answers the number of threads that will run work: 1 hostless, the mesh host's --workers N
;; under the mesh (vs/wasm-threads/transform.py rewires vs.core/prog--available-processors--0 to the TCB's worker
;; count) — never a constant. VSv1 answered os.cpus().length, host-measured (1b37d45e:src/vs/runtime.js:6187-6195);
;; the gap's remedy is "a host capability … with a .vs fallback of 1". The mesh half is
;; vs/wasm-threads/tests/progs/l06_available_processors.vs (run.py row l06-c7-available-processors-mesh: 1 serial,
;; 2 and 4 under --workers 2 / 4).
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): (available-processors) answers
;; the constant 4 (core.vs prog--available-processors--0 [] 4: VSv1's browser fallback, which the first round's test
;; `(= 4 n)` pinned by construction on a 4-CPU box) — FAIL. Green on a builder carrying L06's core.vs; then moves to
;; vs/test/vs/auto-parallel/ (replacing the first round's available-processors-test.vs, deleted with this file's
;; arrival).
(ns l06-c7-available-processors-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest l06-c7-available-processors-hostless-is-one
  (is (integer? (available-processors)))
  (is (= 1 (available-processors))))
