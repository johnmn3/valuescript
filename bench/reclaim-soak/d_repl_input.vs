;; d_repl_input — the REPL engine's shape (vs/repl/repl.vs run-input): inputs evaluated by vs.repl.session/eval-input
;; inside ONE never-ending top-level form, no unit around an input. Each input re-defs one of five vars (a bounded
;; set: what persists is bounded). The by-design journal (rs/journal, one entry an input, kept for replay) is reset
;; every round so the reading is the per-input temporaries alone: the reader's, the analyzer's, the evaluator's.
(ns d-repl-input (:require [soak-lib :as s] [vs.repl.session :as rs]))
(def UNIT 0)
(def session (atom (rs/new-session)))
(defn input! [n]
  (let [[s2 _] (rs/eval-input @session "main" (str "(def x" (mod n 5) " (+ 1 " n " (count [1 2 3])))") (fn [_] nil))]
    (reset! session s2)))
(defn round [r]
  (dotimes [i 5]
    (if (= UNIT 1)
      (let [m (vs.core/rt-unit-begin)] (input! (+ (* r 5) i)) (vs.core/rt-unit-end m))
      (input! (+ (* r 5) i))))
  (reset! rs/journal []))
(s/soak-nounit (if (= UNIT 1) "d_repl_input_unit" "d_repl_input") 60 6 round)
(println "x3" (rs/eval-input @session "main" "x3" (fn [_] nil)))
