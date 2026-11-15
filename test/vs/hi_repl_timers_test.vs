;; vs-test-timeout: 600
;; work: L15 host-interop · constraint: C24, REPL half, split out of
;; hi_repl_methods_test.vs (round 2) so its green REPL deftests sit in the default suite.
;; VSv1 citation: js/setTimeout in an evaluated form runs on the same task loop a compiled program's does (HI-G6-01's
;; contract). RED until a builder carries core.vs THE TASK LOOP and vocab.vs is regenerated against it (the work doc §6
;; landing step): `(run-loop!)` is unresolved in the REPL.
(ns ^{:vs/repl true} hi-repl-timers-test
  "L15 C24: the REPL path's timers are the core's."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [g] (try (g) (catch :default e [:threw (ex-message e)])))
(defn- ev [s] (caught (fn [] (eval (read-string s)))))

(deftest hi-c24-timers-on-the-repl-path
  (testing "js/setTimeout in an evaluated form is the core's task loop, as in a compiled program (HI-G6-01's contract)"
    (is (= [:a :b] (ev "(let [log (atom [])] (js/setTimeout (fn [] (swap! log conj :b)) 20) (js/setTimeout (fn [] (swap! log conj :a)) 10) (run-loop!) @log)")))))
