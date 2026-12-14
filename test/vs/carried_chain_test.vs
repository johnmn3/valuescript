;; vs-test-timeout: 120
(ns carried-chain-test
  "What a program composes in front of itself for the carried namespaces it requires (vs.main.compose carried-chain,
   carried-data, multi-arity-carry). This file requires vs.toolchain.meter and NOT vs.meter.schedule, which meter
   requires: the transitive walk is what gives meter's member code schedule's value defs. MEASURED before (2026-12-14,
   unit 7's probe pair P3 at 56870ce02, VS_SOURCEMAP=0): with the walk one level deep, `(m/inject add3)` refused
   `an operator outside σ v1` {:op 65 :at 24} — schedule's table unread, so i32.const was outside it — and a program
   requiring schedule as well answered 50 bytes. And `(mc/expand-if-not 'a 'b)` — a multi-arity member — trapped
   `RUN-TRIP form 17 vs.macros/expand-if-not`: the call bound the member's trap stub; the program now compiles its own
   copy."
  (:require [vs.toolchain.meter :as m]
            [vs.macros :as mc]
            [clojure.test :refer [deftest is]]))

;; (module (func (result i32) i32.const 1 i32.const 2 i32.add)), meter_inject_test's add3
(def add3
  [0 97 115 109 1 0 0 0
   1 5 1 96 0 1 127
   3 2 1 0
   10 9 1 7 0 65 1 65 2 106 11])

(deftest a-carried-namespace-reads-the-defs-of-the-carried-namespaces-it-requires
  (is (= [[[4 0]]] (m/profile add3)) "σ v1's block fees, read from vs.meter.schedule's table")
  (is (= (+ (count add3) 5 10 5) (count (m/inject add3)))
      "the metered module: the type's 5 bytes, the import section's 10, the charge's 5 (meter_inject_test)"))

(deftest a-carried-multi-arity-defn-answers-both-arities
  (is (= "(if (not a) b)" (pr-str (mc/expand-if-not 'a 'b))))
  (is (= "(if (not a) b c)" (pr-str (mc/expand-if-not 'a 'b 'c)))))
