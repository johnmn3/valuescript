;; ksr_session_step_test.vs — KSR (analyzer.vs KEYED-STATE SCALAR REPLACEMENT) reads a loop's step under THE SESSION, the
;; compile `vs run` of a file takes. THE SESSION asks vs.analyzer/ses-top-forms for the forms that take a top-level
;; form's place, and a bare defn's are `(clojure.core/defn f …)` and its Var's store: a qualified head, which
;; ksr-note-def! does not take. MEASURED before (pair 7741c96927ecb319, 2026-12-30 ET): the step was noted only as its
;; expansion, its `->` already walked into something no template reads, and museum c17 map_loop_state built its state map
;; every step under `vs run` where VS_RUN_SESSION=0 builds none. These run the session's own two calls over the forms.
(ns ksr-session-step-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]))

(defn- form [s] (jw/ir-nth (an/form-vec (rd/read-string-all s nil)) 0))
(defn- in-ns-of [s] (sc/parse-ns-form (form s)))

(def run-text "(defn run [k] (loop [i 0 s {:x 0.0 :n 0}] (if (< i k) (recur (inc i) (step s)) (:x s))))")

;; does the walk take the loop apart once the session was asked for `step-text`'s forms? (slot locals are named ksr$…)
(defn- split? [nsn step-text]
  (let [ns (in-ns-of (str "(ns " nsn ")"))]
    (an/ses-top-forms (form step-text) (sc/sc-new) ns)
    (str/includes? (str (an/ksr-walk-top (form run-text) ns)) "ksr$")))

(deftest a-threaded-step-is-read-as-written
  (is (split? "kss.a" "(defn step [{:keys [x n] :as s}] (-> s (assoc :x (+ x 0.5)) (update :n inc)))")))

(deftest a-plain-step-is-read
  (is (split? "kss.b" "(defn step [{:keys [x n] :as s}] (assoc s :x (+ x 0.5) :n (inc n)))")))

(deftest a-private-step-is-read
  (is (split? "kss.c" "(defn- step [s] (-> s (assoc :x 1.0)))")))

(deftest a-step-asked-again-keeps-its-entry
  (let [t "(defn step [s] (-> s (update :n inc)))"]
    (is (split? "kss.d" t))
    (is (split? "kss.d" t))))

(deftest a-step-defined-twice-is-refused
  (is (split? "kss.e" "(defn step [s] (assoc s :x 1.0))"))
  (is (not (split? "kss.e" "(defn step [s] (assoc s :x 2.0))"))))

(deftest a-step-that-is-no-template-is-left
  (is (not (split? "kss.f" "(defn step [s] (dissoc s :x))"))))
