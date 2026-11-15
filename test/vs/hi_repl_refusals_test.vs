;; vs-test-timeout: 600
;; work: L15 host-interop · constraints: C16 (REPL half), C21
;; The six by-ruling REPL pins of the first round (HI-G1-01, HI-G4-01, HI-G11-01, HI-G12-01, HI-G17-01, HI-G20-01 --
;; honest per the audit) keep their deftest names and move here from host_interop_repl_test.vs, with the helper that
;; answers the evaluated value (no marker that hides it). They hold on the committed builder with the eval.vs messages
;; and under the analyzer's `Unable to resolve symbol: js/<name>` refusal (C1). HI-G1-01's list drops `js/setTimeout`
;; and `js/fetch`, which C24 and C25 now serve (the ruling "We have to have timers", 2026-10-12).
;; And the C16 REPL half (a guard): a required namespace with no source is refused, naming its path as Clojure does.
(ns ^{:vs/repl true} hi-repl-refusals-test
  "L15: the REPL's by-ruling refusals, pinned; a missing namespace is refused by name."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as s]))

(defn- caught [g] (try (g) (catch :default e [:threw (ex-message e)])))

(defn- refused? [r] (and (vector? r) (= :threw (first r))))

(def ^:private absent-js-globals
  '[js/console js/JSON js/RegExp js/Map js/Set js/Buffer js/require js/process.env js/URL js/TextEncoder])

(deftest hi-g1-01-js-globals-absent-by-design
  (testing "every absent js/ global is refused (never a value, never silent nil)"
    (doseq [sym absent-js-globals]
      (let [r (caught (fn [] (eval sym)))]
        (is (refused? r) (str sym " was not refused: " (pr-str r)))))))

(deftest hi-g4-01-js-star-refused
  (testing "(js* ...) is refused; JS source never inlines into the module"
    ;; x is bound: an unbound x would fail symbol resolution before the js* refusal, masking the message pinned here
    (let [r (caught (fn [] (eval (read-string "(let [x 1] (js* \"1 + ~{}\" x))"))))]
      (is (refused? r))
      (is (s/includes? (str (second r)) "js*") (str "message was: " (pr-str (second r)))))))

(deftest hi-g11-01-js-typedarray-ctor-gone
  (testing "js typed-array constructor spellings are refused"
    (doseq [form ["(js/Uint8Array. 4)" "(js/Float64Array. 2)"]]
      (let [r (caught (fn [] (eval (read-string form))))]
        (is (refused? r) (str form " was not refused: " (pr-str r)))))))

(deftest hi-g12-01-js-console-absent
  (testing "js/console is refused"
    (is (refused? (caught (fn [] (eval 'js/console)))))
    (is (refused? (caught (fn [] (eval (read-string "(js/console.log \"x\")"))))))))

(deftest hi-g17-01-detecthost-absent
  (testing "ambient host sniffing is gone: a detectHost call does not resolve"
    (is (refused? (caught (fn [] (eval (read-string "(detect-host)"))))))))

(deftest hi-g20-01-set!-foreign-prop-refused
  (testing "set! on a foreign prop is refused (never a silent no-op)"
    (let [r (caught (fn [] (eval (read-string "(let [obj {:a 1}] (set! (.-p obj) 1))"))))]
      (is (refused? r)))))

(deftest hi-c16-missing-namespace-refused-repl
  ;; Clojure names the path it searched: "Could not locate vs/fetch/nowhere__init.class, vs/fetch/nowhere.clj or
  ;; vs/fetch/nowhere.cljc on classpath." (clojure.lang.RT/load); the REPL's refusal names vs/fetch/nowhere.vs
  (testing "(require '[vs.fetch.nowhere :as f]) names the namespace's path it cannot find"
    (let [r (caught (fn [] (eval (read-string "(require '[vs.fetch.nowhere :as f])"))))]
      (is (refused? r))
      (is (re-find #"Could not locate vs/fetch/nowhere" (str (second r))) (pr-str r)))))
