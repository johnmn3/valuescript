;; gaps: RAM-01 · constraints: C1
(ns macro-table-test
  "RAM-01, C1 — every name in the built-in macro table is reachable from
   a user namespace: `vs.analyzer/lookup-macro` and `vs.macros/builtin-macro-name?` answer every name of ONE shared list,
   `vs.macros/builtin-macro-names`.

   VSv1 contract: one table, BUILTIN_MACROS (`src/vs/macros.js:2169-2250@1b37d45e`), read by `lookupMacro` (`:2311-2313`)
   from the analyzer (`src/vs/analyzer.js:285-330`): a row in the table is reachable by construction. VSv2 kept two
   hand-written copies and they differed by the six `auto-*` rows, which is why `(auto>> …)` read `Unable to resolve
   symbol: auto>>` (RAM-01).

   Not a test of it: test/vs/macros_by_name_test.vs exercises each macro it names by value and has no `auto-*` row, so it
   passed while the lists disagreed."
  (:require [clojure.test :refer [deftest is]]))

(deftest macro-table-single-source
  (doseq [nm (vs.macros/builtin-macro-names)]
    (is (and (some? (vs.analyzer/lookup-macro nm)) (vs.macros/builtin-macro-name? nm)) nm)))

(deftest macro-table-not-vacuous
  (is (every? #(contains? (set (vs.macros/builtin-macro-names)) %)
              ["auto>>" "auto>" "auto-par>>" "auto-walk" "auto-defn" "auto-ns" "when" "=>>" "w/deflayout"])))

(deftest macro-table-answers-non-members-nil
  (is (nil? (vs.analyzer/lookup-macro "not-a-builtin-macro")))
  (is (false? (vs.macros/builtin-macro-name? "not-a-builtin-macro"))))
