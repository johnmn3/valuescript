;; gaps: APF-2 APF-10 · constraints: C5 C11
;;
;; C5: each of auto>>, auto>, auto-par>>, auto-walk, auto-defn, auto-ns expands from user code (VSv1's six registry
;; rows, 1b37d45e:src/vs/macros.js:2228-2234); the analyzer's lookup-macro and vs.macros/builtin-macro-name? agree on
;; all six names (the two-table rule, analyzer.vs lookup-macro; macros_by_name_test.vs:1-20 "A macro whose row is
;; missing from EITHER list stops expanding"). The head of the one-step expansion changes, so the form was a macro.
;; The second deftest is the shape observation the first round only proxied by value: auto-par>> dispatches a
;; two-chunk input, auto>> dispatches nothing.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): every (auto… ) form is echoed
;; unchanged by macroexpand-1 (R3) and the counters' rows do not exist. Green on a builder carrying L11's analyzer
;; (lookup-macro = builtin-macro-name?, landed on the integration tip) AND L06's core.vs; then moves to
;; vs/test/vs/auto-parallel/. Runtime macroexpand-1 needs the REPL engine, hence ^:vs/repl.
(ns ^:vs/repl l06-c5-auto-macros-reachable-test
  (:require [clojure.test :refer [deftest is testing are]]
            [l06-fixtures :refer [l06-data]]
            [l06-par-stats :refer [l06-par-stats l06-par-reset!]]))

(deftest l06-c5-auto-macros-expand-from-user-code
  (are [form head] (= head (first (macroexpand-1 form)))
    '(auto>> (range 10) (map inc) (reduce +)) 'reduce
    '(auto> [1 2 3] (conj 4) (count)) 'count
    '(auto-par>> (range 2048) (map inc)) 'apply
    '(auto-walk (let [x 1] x)) 'let
    '(auto-defn f [x] x) 'defn
    '(auto-ns (def a 1)) 'def))

(deftest l06-c5-auto-par-dispatches-where-auto-does-not
  (l06-par-reset!)
  (auto-par>> (l06-data 1 2048) (map inc))
  (is (= 2 (first (l06-par-stats))))
  (l06-par-reset!)
  (auto>> (l06-data 1 2048) (map inc))
  (is (= 0 (first (l06-par-stats)))))
