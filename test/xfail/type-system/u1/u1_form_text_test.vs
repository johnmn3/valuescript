;; vs-test-timeout: 120
;; gaps: TS-U1.12
(ns u1-form-text-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §6, unit 1 → unit 5): the type of one
   reader form, read against the env as it stands. Unit 5's walk meets a site's source as a form, before the root that
   holds it is analyzed (U5-fused-pipelines.md, ledger of 2026-12-18: \"unit 1 has no reader of one form in an
   environment\"). vs.analyzer/ty-form-text is that reader: (ty-form-text form params nsc) -> a type's text or nil.
   Written 2026-12-18, not built, not run.
   - a ground form answers its type's text;
   - a form over a local answers a text with a variable where the local's type decides;
   - a form that would define and inference disarmed answer nil, and nothing throws;
   - the read writes no summary: the env's texts are the same before and after."
  (:require [clojure.test :refer [deftest is]]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]))

(defn- form [s] (jw/ir-nth (an/form-vec (rd/read-string-all s nil)) 0))
(defn- text [s params] (an/ty-form-text (form s) params (sc/nsc-new nil)))

(deftest a-ground-form-answers-its-type
  (an/ty-arm! true)
  (is (= "[:tuple :long :double]" (text "[1 2.5]" [])))
  (is (= ":long" (text "(count [1 2 3])" [])))
  (is (= ":string" (text "(str 1 2)" [])))
  (is (= ":long" (text "(let [v 1] (inc v))" []))))

(deftest a-form-over-a-local-answers-a-variable
  (an/ty-arm! true)
  (is (some? (re-find #"^\[:or :nil t\d+\]$" (text "(first xs)" ["xs"]))))
  (is (some? (re-find #"^t\d+$" (text "xs" ["xs"]))))
  (is (= ":long" (text "(count xs)" ["xs"]))))

;; NEGATIVE: no type is nil, never a guess and never a throw
(deftest no-type-is-nil
  (an/ty-arm! true)
  (is (nil? (text "(def x 1)" [])))                   ;; it would define
  (is (nil? (text "(do (defn f [] 1) (f))" [])))
  (an/ty-arm! false)
  (is (nil? (text "[1 2.5]" [])))                     ;; disarmed
  (an/ty-arm! true))

(deftest the-read-writes-no-summary
  (an/ty-arm! true)
  (let [before (an/ty-summary "vs.core/count")
        _ (text "(count [1 2 3])" [])
        _ (text "(first xs)" ["xs"])]
    (is (= before (an/ty-summary "vs.core/count")))
    (is (nil? (an/ty-summary "fn*")))
    (is (= (text "[1 2.5]" []) (text "[1 2.5]" [])))))   ;; the same form twice: the same text
