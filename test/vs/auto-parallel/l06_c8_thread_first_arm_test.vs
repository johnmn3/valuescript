;; gaps: APF-3 · constraints: C8
;;
;; C8: (=> coll step…) places the collection last in the emitted parallel head — the same head thread-last-head? names
;; (VSv1 1b37d45e:src/vs/macros.js:1395-1413: _THREAD_LAST_FORMS = sequence partition-all pmap apply par-xf-apply;
;; macros.vs thread-last-head? / path-step / fused-thread-first) — and equals (->> coll step…) on 5, 3000 and 10000
;; elements. flush-par-xfs emits pmap-sync (the shipped shape; VSv1's explicit =>> emitted pmap over partition-all the
;; same way); the first round's thread-pmap-chunks head, which thread-last-head? did not list, had => build
;; (thread-pmap-chunks <coll> (fn …)) with f and chunks swapped (the regression triage's ISeq-from-Long trap x4).
;; The pins auto_par_fuse_test.vs:50 and tl_04b_fusion_equals_unfused_test.vs:33 stay green by this design.
;;
;; On the committed builder (chain10, measured 2026-10-13 7:00 PM ET) this file is GREEN (R6: the triage's
;; flush-par-xfs already emits pmap-sync there); it is the regression pin of C8's design and moves to
;; vs/test/vs/auto-parallel/ with the unit. Runtime macroexpand-1 needs the REPL engine, hence ^:vs/repl.
(ns ^:vs/repl l06-c8-thread-first-arm-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest l06-c8-thread-first-places-the-collection-last
  (let [e (macroexpand-1 '(=> (range 10) (map inc) (filter odd?)))]
    (is (= 'apply (first e)))
    (let [p (nth e 2)]
      (is (= 'pmap-sync (first p)))
      (is (= 'fn (first (nth p 1))))
      (is (= 'partition-all (first (nth p 2)))))))

(deftest l06-c8-thread-first-equals-thread-last-reference
  (doseq [n [5 3000 10000]]
    (is (= (->> (range n) (map inc) (filter odd?)) (=> (range n) (map inc) (filter odd?))) (str "n=" n))))
