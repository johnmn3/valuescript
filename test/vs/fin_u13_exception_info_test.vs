(ns fin-u13-exception-info-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 13 — an ExceptionInfo is no map (core.vs prog--ex-info--3: a typed value of kind 2, as a deftype
;; instance; program-runtime $pthrow_nocount_t). Every expectation is JVM Clojure 1.12.0's, read on the work's box.
;; Before (MEASURED on the UP1 final collation's builder, 570ba338): (map? (ex-info "x" {})) true, two equal ex-infos
;; `=`, their count and seq their entries'.

(deftype Fu13T [x])

(deftest fu13-ex-info-is-no-map
  (let [e (ex-info "x" {:a 1})]
    (is (not (map? e)))
    (is (not (coll? e)))
    (is (instance? clojure.lang.ExceptionInfo e))
    (is (= "clojure.lang.ExceptionInfo" (.getName (class e))))
    (is (= {:a 1} (ex-data e)))
    (is (= "x" (ex-message e)))
    (is (= e e))
    (is (not= (ex-info "x" {}) (ex-info "x" {})))
    (is (= :iae (try (seq (ex-info "x" {})) (catch IllegalArgumentException _ :iae))))
    (is (= "Don't know how to create ISeq from: clojure.lang.ExceptionInfo"
           (try (seq (ex-info "x" {})) (catch IllegalArgumentException e (ex-message e)))))
    (is (= "count not supported on this type: ExceptionInfo"
           (try (count (ex-info "x" {})) (catch UnsupportedOperationException e (ex-message e)))))
    (is (= {:b 2} (try (throw (ex-info "y" {:b 2})) (catch clojure.lang.ExceptionInfo e (ex-data e)))))
    (is (= "c" (ex-message (ex-cause (ex-info "x" {} (ex-info "c" {}))))))))

(deftest fu13-deftype-has-no-count
  (is (= "count not supported on this type: Fu13T"
         (try (count (->Fu13T 1)) (catch UnsupportedOperationException e (ex-message e))))))
