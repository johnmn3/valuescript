;; vs-test-timeout: 120
(ns l10.error-representation-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L10 C17 (numstr-11) — the error representation vs/docs/semantics.md "## Errors: what a catch receives" states:
;; a runtime raise is a Throwable carrying the JDK class (`:vs-type`) and the message, catchable by class and by
;; :default / Object; `ex-message` is the message, `ex-data` is nil; `ex-info` is an ExceptionInfo with its data.
;; Citation: UP1 A3 (A3-REPORT.md:98: "every runtime raise a THROWABLE of the JDK's class; ex-info an ExceptionInfo");
;; Clojure's (ex-message e) / (ex-data e) / catch-by-class agree (oracle: babashka 1.13.225, R14 last row:
;; (try (/ 1 0) ...) => [java.lang.ArithmeticException "Divide by zero" nil]).

(deftest c17-a-runtime-raise-is-a-throwable-of-its-jdk-class
  (is (= [{:vs-type "java.lang.IndexOutOfBoundsException" :message "nth: index out of bounds: 5"}
          "Divide by zero" nil true]
         [(try (nth [1 2] 5) (catch :default e e))
          (try (/ 1 0) (catch :default e (ex-message e)))
          (try (/ 1 0) (catch :default e (ex-data e)))
          (try (/ 1 0) (catch :default e (instance? Exception e)))])))

(deftest c17-ex-info-and-catch-by-class
  (is (= [:by-class "m" {:a 1}]
         [(try (quot 5 0) (catch ArithmeticException e :by-class) (catch :default e :other))
          (try (throw (ex-info "m" {:a 1})) (catch :default e (ex-message e)))
          (try (throw (ex-info "m" {:a 1})) (catch :default e (ex-data e)))])))
