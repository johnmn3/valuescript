;; gaps: L15-C19 L15-C20 · constraints: L15/C19 L15/C20
;; work: L15 host-interop · constraints: C19, C20
;; JS citation: Number.isNaN / Number.isFinite are total and answer booleans; Number(x) is ToNumber (a string is trimmed,
;; "" is 0, a full numeric literal parses, anything else NaN; null 0; true 1, false 0). The kernel's own contract:
;; program_runtime.vs "the two predicates are total (a non-number answers false as in JS)". RED today: nil for a
;; non-number, a wasm trap for ##NaN and for (js/Number.isFinite 1.5), `4` for (js/Number "4.5").
(ns hi-js-number-rows-test
  "L15 C19/C20: the js/Number.* rows are total booleans and js/Number coerces as JS Number()."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c19-number-predicates-total-booleans
  (is (false? (js/Number.isNaN "x")))
  (is (true? (js/Number.isNaN ##NaN)))
  (is (false? (js/Number.isNaN 1.5)))
  (is (false? (js/Number.isFinite "x")))
  (is (true? (js/Number.isFinite 1.5)))
  (is (false? (js/Number.isFinite ##Inf)))
  (is (true? (js/Number.isFinite 7))))

(deftest hi-c19-object-is-total-boolean
  (is (true? (js/Object.is 1 1)))
  (is (false? (js/Object.is 1 2)))
  (is (true? (js/Object.is ##NaN ##NaN)))
  (is (false? (js/Object.is 0.0 -0.0))))

(deftest hi-c20-js-number-coerces-as-js
  (is (= 4.5 (js/Number "4.5")))
  (is (= 42 (js/Number "42")))
  (is (= 7 (js/Number " 7 ")))
  (is (= 0 (js/Number "")))
  (is (= 0 (js/Number nil)))
  (is (= 1 (js/Number true)))
  (is (= 0 (js/Number false)))
  (is (js/Number.isNaN (js/Number "abc"))))
