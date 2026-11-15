;; gaps: ASYNC-09 ASYNC-10 ASYNC-12 · constraints: C8 C18 C19
;;
;; Clojure: `deliver` answers the promise the first time and nil after, `(deref p ms tv)` of an undelivered promise
;; answers tv (clojure.core/deliver, promise); the reader reads `@x` as `(deref x)`, so `@@x` is `(deref (deref x))`
;; (LispReader.DerefReader; VSv1 read `@@` as js-await, retired with the JS host); `Thread/sleep` blocks (the
;; answer of the bare `Thread/sleep` row is C19's open question, vs/docs/semantics.md "Futures and sleep").
(ns future-pins-test
  "L13 C8, C18, C19: deliver, @@, sleep."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest deliver-contract
  (testing "C8 (ASYNC-12): the promise the first time, nil after; a timed deref of an undelivered promise answers tv"
    (is (= [true nil 1 :tv]
           (let [p (promise)]
             [(identical? p (deliver p 1)) (deliver p 2) @p (deref (promise) 5 :tv)])))))

(deftest deref-of-deref
  (testing "C18 (ASYNC-09): @@x is (deref (deref x)); on a future of a future, one blocking join per level"
    (is (= 7 (let [f (future (future 7))] @@f)))
    (is (= 7 (let [f (future (future 7))] (deref (deref f)))))
    (is (= 5 (let [a (atom (atom 5))] @@a)))))

(deftest sleep-blocks
  (testing "C19 (ASYNC-10): Thread/sleep blocks the calling thread for at least the requested time (WASI poll_oneoff)"
    (let [t0 (System/currentTimeMillis)]
      (Thread/sleep 30)
      (is (>= (- (System/currentTimeMillis) t0) 25) "it blocked"))
    (is (nil? (java.lang.Thread/sleep 1)) "the Java spelling answers nil, as java.lang.Thread.sleep does")))
