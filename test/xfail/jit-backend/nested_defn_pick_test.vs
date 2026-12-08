;; gaps: JIT-03 · constraints: L12/C1
(ns vs.jit-backend-nested-defn-pick-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 C1 (JIT-03), the branch-pick VALUE (round 5, audit M4): when the same name is defined in both arms of a branch, the
;; arm that RUNS defines the var, and the name answers that arm's body. JVM Clojure 1.12.0 (clojure-1.12.0.jar + spec.alpha
;; 0.5.238 + core.specs.alpha 0.4.74, `java -cp ... clojure.main`, measured 2026-10-14):
;;   (if false (defn pf [] 1) (defn pf [] 2)) (pf)                                            -> 2
;;   (if true  (defn pt [] 1) (defn pt [] 2)) (pt)                                            -> 1
;;   (if false (defn pm ([a] 1) ([a b] 2)) (defn pm ([a] 3) ([a b] 4))) [(pm 1) (pm 1 2)]   -> [3 4]
;;   (if true  (defn pmt ([a] 1) ([a b] 2)) (defn pmt ([a] 3) ([a b] 4))) [(pmt 1) (pmt 1 2)] -> [1 2]
;; Before round 3 the hoist lifted both defs to top-level defs of one name and the link kept the FIRST whichever branch ran:
;; the committed builder answers 1 for the first row (a wrong answer, silent) and gaps the multi-arity rows (rc 77). Round 3 lifts a
;; branch-nested fn body under a private name instead; that name was the public name alone, so two same-named defs still lifted to
;; ONE name and the link's resolution gave both sites one body. Round 5 names each lifted body by its site
;; (program_runtime.vs $hb_lift: 0x01 "hb" + name + "#" + the site's address), so each branch's def is its own def.
;; Leg: a builder carrying program_runtime.vs $hb_lift (a chain's gen2): VALUESCRIPT_PATH=<gen2.wasm> VS_TEST_DIR=test/xfail/jit-backend
;; bin/vs test -v nested_defn_pick (from vs/). Red-first on the committed builder: see the commit body.

(if false (defn pf [] 1) (defn pf [] 2))
(if true (defn pt [] 1) (defn pt [] 2))
(if false (defn pm ([a] 1) ([a b] 2)) (defn pm ([a] 3) ([a b] 4)))
(if true (defn pmt ([a] 1) ([a b] 2)) (defn pmt ([a] 3) ([a b] 4)))
(cond false (defn pc [] 1) true (defn pc [] 2) :else (defn pc [] 3))

(deftest single-arity-else-arm-defines-the-var
  (is (= 2 (pf)) "the else arm ran: its body, not the first definition's")
  (is (= 1 (pt)) "the then arm ran"))

(deftest multi-arity-else-arm-defines-the-var
  (is (= [3 4] [(pm 1) (pm 1 2)]) "the else arm ran: both of its arities")
  (is (= [1 2] [(pmt 1) (pmt 1 2)]) "the then arm ran: both of its arities"))

(deftest cond-picks-the-middle-arm
  (is (= 2 (pc)) "the second cond clause ran"))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-nested-defn-pick-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
