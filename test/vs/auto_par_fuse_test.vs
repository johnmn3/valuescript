(ns ^:vs/repl auto-par-fuse-test
  "G1 — whole-program auto-parallel rewrite absent (MISSING).

   VSv1 semantics: the auto-par-fuse pipeline rewrote every program
   automatically — transducer chains were unwound into flat step lists,
   classified, fused into (comp xf1 xf2 ...), and parallel-safe groups were
   dispatched chunked across the worker pool by default (docs/auto-par-fuse/).

   VSv2 today: no whole-program rewrite pass exists. The fusion/parallel
   machinery (transducify-thread, flush-par-xfs — vs/src/vs/macros.vs:2104-2131)
   is reachable only through the explicit threading macros (x> x>> => =>>)
   (vs/src/vs/macros.vs:3565-3568). Plain
   (reduce + (filter odd? (map inc (range n)))) compiles exactly as written.

   The ns carries ^:vs/repl: macroexpand runs at run time through the REPL-mode
   runtime compiler (vs compile --repl carries it; `vs test` honors the ns
   form's ^:vs/repl marker the same way).

   T1.1 is conformance: it PASSES today by showing the absence (no pmap-sync
   shape in the plain chain's expansion) and INVERTS when the pipeline lands.
   The second assertion in T1.1 keeps the detector honest: the same walk DOES
   find pmap-sync in the explicit (=> ...) macro's expansion, so the walk is
   not vacuous. T1.2 pins the no-fuse escape valve's identity contract.

   (The six auto-* macros and pmap/pmap-sync serial behavior are section 5
   auto-parallel's tests, not this plan's — this plan covers only the pipeline
   hook.)

   Test plan: docs/test-plans/reader-analyzer-test-plan.md (G1, T1.1-T1.2)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- tree-contains-sym?
  "true when the symbol s occurs anywhere in the form (exact symbol match)"
  [form s]
  (cond
    (= form s) true
    (coll? form) (boolean (some #(tree-contains-sym? % s) form))
    :else false))

(def ^:private plain-chain '(reduce + (filter odd? (map inc (range n)))))
(def ^:private explicit-par '(=> (range 100000) (map inc) (filter odd?)))

(deftest auto-fuse-pipeline-absent
  (testing "T1.1: no whole-program rewrite introduces the parallel-dispatch shape.
            CONFORMANCE (missing): passes today by showing the absence; when the
            pipeline lands, this test INVERTS — the plain chain's expansion MUST
            contain the pmap-sync shape unless wrapped in no-fuse."
    (is (not (tree-contains-sym? (macroexpand plain-chain) 'pmap-sync))
        "the plain transducer chain compiles exactly as written")
    (is (tree-contains-sym? (macroexpand explicit-par) 'pmap-sync)
        "the detector is not vacuous: the explicit => macro does emit pmap-sync")))

(deftest auto-fuse-escape-valve-no-fuse
  (testing "T1.2: no-fuse is the identity today — the documented escape valve
            (expand-no-fuse, vs/src/vs/macros.vs:1223, wired as a macro at :3547)"
    (is (= '(reduce + (filter odd? (map inc (range 1000))))
           (macroexpand '(no-fuse (reduce + (filter odd? (map inc (range 1000))))))))))
