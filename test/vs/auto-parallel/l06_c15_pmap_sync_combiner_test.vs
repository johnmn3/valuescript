;; gaps: APF-7 · constraints: C15
;;
;; C15: (pmap-sync f coll combiner) accepts the third argument and ignores it, answering what (pmap-sync f coll)
;; answers — VSv1 dc4ac6154^:src/vs/thread.js:705-710 ("Extra args beyond (f, coll) — the rewriter's combiner rides
;; the OUTER reduce, never this fn — are accepted and ignored"), 67a2cd0d4:src/vs/runtime.js:4482-4499 (a 2-parameter
;; row; a third argument dropped); vs/src/vs/thread.vs's 3-arity contract comment.
;;
;; On the committed builder (chain10, measured 2026-10-13 7:00 PM ET) this file is GREEN (R4b re-measured: [3 3]; the
;; 3-arity row core.vs prog--thread-pmap-sync--3 is carried); it is C15's regression pin and moves to
;; vs/test/vs/auto-parallel/ with the unit.
(ns l06-c15-pmap-sync-combiner-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest l06-c15-pmap-sync-three-arity-ignores-the-combiner
  (is (= [3 3] (pmap-sync (fn [c] (reduce + c)) [[1 2] [3]] +)))
  (is (= (pmap-sync inc (range 3000)) (pmap-sync inc (range 3000) +)))
  ;; the combiner rides the outer reduce the caller writes
  (is (= 6 (reduce + (pmap-sync (fn [c] (reduce + c)) [[1 2] [3]] +)))))
