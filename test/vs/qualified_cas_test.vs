(ns qualified-cas-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Register #56. `vs.core/compare-and-set!` called QUALIFIED RUN-TRIPs
;; (`RUN-TRIP form N vs.core/compare-and-set!`, with the callee counted
;; unresolved) where the unqualified call works. Root cause (bucket O,
;; 2026-10-23): vs.core had NO public `compare-and-set!` defn — only the
;; internal program row `prog--compare-and-set!--3`, which the analyzer's
;; unqualified lowering reaches directly. Every sibling atom fn (reset!,
;; swap!, add-watch, remove-watch) has a public defn delegating to its
;; prog-- row, and a public var record in vs/records/vs.core/ (swap!,
;; reset!); compare-and-set! had neither, so a qualified reference — which
;; resolves through the public var — found nothing and the link installed
;; its throw stub. Fix: the missing public defn in vs/src/vs/core.vs,
;; delegating to prog--compare-and-set!--3 behind -atom-check!, exactly
;; the reset!/swap! pattern.
;; MEASURED on the shipped builder of cc49a14e (2026-10-23, before the
;; fix): this file's qualified shapes die at load with the RUN-TRIP
;; above (evidence: bucket O .work/p56.log / p56b.log on the work
;; branch). GREEN is owed from the first builder cut over the fixed
;; core.vs (the coordinator's collective by-form build).

(deftest qualified-compare-and-set
  (testing "qualified CAS wins and loses like the unqualified call"
    (let [a (atom 10)]
      (is (true? (vs.core/compare-and-set! a 10 20)))
      (is (= 20 @a))
      (is (false? (vs.core/compare-and-set! a 10 30)))
      (is (= 20 @a))
      (is (true? (compare-and-set! a 20 30)))
      (is (= 30 @a)))))

(deftest qualified-atom-siblings-unchanged
  (testing "the qualified siblings that already worked still work"
    (let [a (atom 1)]
      (is (= 2 (vs.core/swap! a inc)))
      (is (= 5 (vs.core/reset! a 5)))
      (is (= 5 @a)))))
