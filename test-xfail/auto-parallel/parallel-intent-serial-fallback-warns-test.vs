;; vs-test-timeout: 300
;; gaps: APF-2 APF-4 · constraints: C6 C3
;;
;; The gap doc's own words: "pmap / pmap-sync silently serial — code written for parallelism gets none, WITH NO
;; WARNING." The deleted fusor's Diagnostic band (a8f515179^:test/vs/auto-par-fuse/phase-1-cost-model-test.vs)
;; answered auto-explain as the rewritten form; VSv1's contract (a8f515179^:src/vs/macros.js:2402-2411) is the quoted
;; form. RETARGETED (sub-plan C12) from the first round's map shape {:form :expansion :dispatch :warning} to C6's
;; contract: the expansion shapes are read with macroexpand-1 (pmap → thread-pmap, pmap-sync → thread-pmap-sync,
;; =>> → apply concat / pmap-sync / partition-all), and the diagnostic is the METADATA of the quoted form auto-explain
;; answers (:vs/dispatch, :vs/warning), so the value stays the form.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): (auto-explain (pmap inc (range
;; 10))) answers the first round's map (R8e) and carries no metadata (R8f). Green on a builder carrying L06's
;; macros.vs; then moves back to vs/test/vs/auto-parallel/. Runtime macroexpand-1 needs the REPL engine (UP1 C2 —
;; a statically compiled artifact carries no eval), hence ^{:vs/repl true}; forms are built with `list` at runtime
;; (a quoted literal would take the analyzer's compile-time constant fold, UP1 D2).
(ns ^{:vs/repl true} auto-parallel.parallel-intent-serial-fallback-warns-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest parallel-intent-serial-fallback-warns
  (testing "pmap dispatches to the parallel engine, not the silent serial map"
    (is (= '(thread-pmap inc (range 10)) (macroexpand-1 (list 'pmap 'inc (list 'range 10))))
        "pmap rewrites to thread-pmap — the parallel engine"))
  (testing "pmap-sync still rewrites to thread-pmap-sync"
    (is (= '(thread-pmap-sync inc (range 10)) (macroexpand-1 (list 'pmap-sync 'inc (list 'range 10))))))
  (testing "=>> is the three-form parallel dispatch over 1024-chunks, the collection last"
    (let [e (macroexpand-1 (list '=>> (list 'range 10) (list 'map 'inc)))]
      (is (= 'apply (first e)))
      (is (= 'pmap-sync (first (nth e 2))))
      (is (= '(partition-all 1024 (range 10)) (nth (nth e 2) 2)))))
  (testing "auto-explain answers the rewritten form, with the dispatch decision as metadata"
    (let [info (auto-explain (pmap inc (range 10)))]
      (is (= '(thread-pmap inc (range 10)) info) "the expansion IS the answer")
      (is (= :parallel (:vs/dispatch (meta info))) "single-coll pmap dispatches parallel")
      (is (nil? (:vs/warning (meta info))) "no serial fallback to warn about")))
  (testing "auto-explain names the tiny-seed serial fallback of auto-par>>"
    (let [info (auto-explain (auto-par>> [1 2 3] (map inc)))]
      (is (= :sequential (:vs/dispatch (meta info))))
      (is (some? (:vs/warning (meta info)))
          "a diagnostic names the serial fallback for seeds under m-auto-par-min-size")))
  (testing "auto-explain names the multi-coll serial fallback"
    (let [info (auto-explain (pmap + [1 2 3] [4 5 6]))]
      (is (= '(map + [1 2 3] [4 5 6]) info))
      (is (= :serial (:vs/dispatch (meta info))) "multi-coll pmap has no parallel dispatch")
      (is (some? (:vs/warning (meta info))) "a diagnostic names the serial fallback"))))
