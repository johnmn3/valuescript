;; gaps: RE-14 · constraints: L04/C18
;; vs-test-timeout: 300
(ns l04-c18-unit-scan-cost-test
  "L04 C18 (RE-14, perf) -- FAILS TODAY: no unit scan exists. First red:
   js/kr.unit_scan_visits -- the js/kr spelling of the plan's
   rt-kstat-unit-scan-visits hook -- does not exist (RUN-TRIP).
   The scan costs what the unit made, not what the program holds: it
   starts at the unit's writes and stops at any block born before the
   unit, so a 1,000,000-entry map the program holds is never walked.
   A slowdown is reported as a number, never answered by turning the
   scan off (the 1BRC before/after is L05/L17's to record)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest unit-scan-is-local
  (testing "with a 1,000,000-entry map held, 1,000 tasks making a 100-element vector each: scan visits per task stay under 1,000"
    (let [big (atom (zipmap (range 1000000) (range 1000000)))
          v0 (js/kr.unit_scan_visits)]
      (dotimes [_ 1000] (set-timer! (fn [] (vec (range 100))) 0 false))
      (run-loop!)
      (is (= 1000000 (count @big)) "the held map is untouched")
      (is (< (/ (- (js/kr.unit_scan_visits) v0) 1000) 1000)
          "visited blocks per task are bounded by the unit's own work"))))
