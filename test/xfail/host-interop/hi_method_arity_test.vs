;; gaps: L15-C5 · constraints: L15/C5
;; work: L15 host-interop · constraint: C5, compiled path
;; Clojure citation: clojure.lang.Reflector -- invokeMatchingMethod's "No matching method toLowerCase found taking 2 args for
;; class java.lang.String" (String has no 2-argument toLowerCase; its 1-argument one is toLowerCase(Locale), which Clojure
;; calls — a Long argument is then a ClassCastException, not this refusal, so the 1-argument call is not this file's
;; contract), and invokeNoArgInstanceMember's "No matching field found: slice for class java.lang.String" at 0
;; arguments (the reflector reads a no-arg member as a field; vs.interop/invoke* answers the same) — an IllegalArgumentException
;; a program catches; abi.md §Catching every failure: a trip "is never caught". RED today:
;; `RUN-TRIP form 0 slice` (the served host leg at a non-served arity is an uncatchable trip) -- the file is WALLED.
(ns hi-method-arity-test
  "L15 C5: a served method name at an arity the compiled path does not serve is a catchable IllegalArgumentException."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c5-non-served-arity-is-illegal-argument-aot
  (testing "slice with 0 args"
    (let [e (try (.slice "abc") (catch :default e e))]
      (is (= "java.lang.IllegalArgumentException" (:vs-type e)))
      (is (re-find #"No matching field found: slice for class java.lang.String" (str (ex-message e))))))
  (testing "toLowerCase with 2 args"
    (let [e (try (.toLowerCase "ABC" 1 2) (catch :default e e))]
      (is (= "java.lang.IllegalArgumentException" (:vs-type e)))
      (is (re-find #"No matching method toLowerCase found taking 2 args for class java.lang.String" (str (ex-message e))))))
  (testing "substring with 0 args"
    (let [e (try (.substring "abc") (catch :default e e))]
      (is (= "java.lang.IllegalArgumentException" (:vs-type e)))
      (is (re-find #"No matching field found: substring for class java.lang.String" (str (ex-message e)))))))
