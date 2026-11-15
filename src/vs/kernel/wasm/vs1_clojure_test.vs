;; vs1_clojure_test.vs — clojure.test's RUNTIME for a compiled `.vs` test
;; program.
;;
;; `deftest` / `is` / `testing` are macros (macros.vs expand-deftest, m08-report): a `deftest` is
;; `(do (def name true) body…)` run at load, and every `is` expands to
;; `(if test (report-pass!) (report-fail! failstr))`. This file supplies the functions those
;; expansions CALL, plus the summary line. The compile verb reads it in front of the test file
;; (`valuescript.wasm compile link <template> test vs1_clojure_test.vs <file>`, boot.wat; the
;; leg script vs/scripts/vs-wasm-leg adds it when the file mentions clojure.test), so its defs
;; are compiled, linked and run with the program, and the linked driver calls
;; `-vs-test-summary` after the file's last form. The line it prints is what the test
;; contract (vs/scripts/vs-wasm-leg) parses: `N passed, M failed`.
;;
;; `*test-results*` is a result object, `{":pass" n ":fail" m}`, that suite files can read at
;; the end (`(aget (deref *test-results*) ":pass")`); the two report fns keep it current.
(def -vs-test-pass (atom 0))
(def -vs-test-fail (atom 0))
(def *test-results* (atom {":pass" 0 ":fail" 0}))
(defn -vs-test-results! [] (reset! *test-results* {":pass" @-vs-test-pass ":fail" @-vs-test-fail}) nil)
(defn report-pass! [] (reset! -vs-test-pass (inc @-vs-test-pass)) (-vs-test-results!))
(defn report-fail! [msg] (reset! -vs-test-fail (inc @-vs-test-fail)) (println msg) (-vs-test-results!))
(defn -vs-test-summary [] (println (str @-vs-test-pass " passed, " @-vs-test-fail " failed")))
