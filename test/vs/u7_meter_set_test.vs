;; vs-test-timeout: 120
(ns u7-meter-set-test
  "Unit 7 (docs/metering.md, program_runtime.vs THE METER): `(rt-meter-set! n)` makes meter_left exactly n. MEASURED
   before (2026-12-16, #17's pair 55fcc91c9ae8edbf, gate 23 `cost pins`): meter_set read n through pint64's f64, so
   i64 max — the no-budget state vs.cost.pin/spent restores after every measurement — rounded to 2^63 and
   i64.trunc_f64_s trapped (`run trap: <wasm function 3477>`; u7_axiom_pins_test and u7_pin_test walled on it), and a
   long past 2^53 was set rounded. meter_set now reads n through the checked num-long door (sst_lng)."
  (:require [vs.cost.pin :as pin]
            [clojure.test :refer [deftest is]]))

(def ^:private unlimited 9223372036854775807)   ;; meter_left with no budget set

;; what meter_left reads right after (rt-meter-set! n); the meter is unlimited again after
(defn- reads-back [n]
  (try (vs.core/rt-meter-set! n) (vs.core/rt-meter-left)
       (finally (vs.core/rt-meter-set! unlimited))))

(deftest the-no-budget-state-is-set-exactly
  (is (= unlimited (reads-back unlimited)) "i64 max, read through f64, was 2^63: the trap")
  (is (= 9223372036854775806 (reads-back 9223372036854775806)))
  (is (= unlimited (vs.core/rt-meter-left)) "and stays so after"))

(deftest a-long-past-2-to-the-53-is-set-exactly
  (is (= 9007199254740993 (reads-back 9007199254740993)) "f64 rounded it to 9007199254740992")
  (is (= 4611686018427387905 (reads-back 4611686018427387905))))

(deftest the-other-integers-it-takes
  (is (= 0 (reads-back -5)) "below 0 reads as 0")
  (is (= 0 (reads-back 0)))
  (is (= 1000 (reads-back 1000.0)) "an integral Double is a long")
  (is (= :refused (try (reads-back 1.5) :set (catch :default _ :refused))) "a fractional one is not")
  (is (= unlimited (vs.core/rt-meter-left))))

(deftest spent-leaves-the-meter-unlimited
  (is (= 0 (pin/spent (fn [] (reduce + (range 10))))) "this namespace is not metered")
  (is (= unlimited (vs.core/rt-meter-left)))
  (is (= :thrown (try (pin/spent (fn [] (throw (ex-info "x" {})))) (catch :default _ :thrown))))
  (is (= unlimited (vs.core/rt-meter-left)) "also when the thunk throws"))
