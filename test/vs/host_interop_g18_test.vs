(ns host-interop-g18-test
  "HI-G18 — embedder exceptions (CORRECTNESS, deliberate model change).

  VSv1: a throwing JS interop call propagated the JS Error object. VSv2:
  values, not host objects, cross the boundary.

  HI-G18-01 and HI-G18-03's host half are retired (L15 C18): they printed SKIP and
  asserted nothing but a constant, claiming the only embedder fixture is JavaScript. The embedder-
  exception contract (a throwing import arrives as the ex-info {:message \"host exception\"
  :data {:type :host-exception}}, vs/docs/abi.md §Exceptions) is pinned with no JavaScript by
  `bash vs/test/host-exception/run` (a WAT embedder whose path_open throws)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as s]))

(deftest hi-g18-02-runtime-refusals-shaped
  (testing "slurp refusal is the java.io.FileNotFoundException map"
    (let [e (try (slurp "no-such") (catch :default e e))]
      (is (= "java.io.FileNotFoundException" (:vs-type e)))
      (is (s/includes? (:message e) "no-such"))))
  (testing "reader errors are the documented reader-exception ex-info"
    (let [e (try (read-string "(1 2") (catch :default e e))]
      (is (= :reader-exception (:type (:data e))))
      (is (integer? (:line (:data e))))
      (is (integer? (:col (:data e))))))
  (testing "arity misses are the Clojure arity error"
    (let [msg (try ((fn [a b] a) 1) (catch :default e (ex-message e)))]
      (is (s/includes? msg "Wrong number of args")))))

(deftest hi-g18-03-catch-default-receives-value
  (testing "a program throw arrives as the ex-info value with :data intact"
    (let [e (try (throw (ex-info "x" {:k 1})) (catch :default e e))]
      (is (= "x" (ex-message e)))
      (is (= {:k 1} (ex-data e))))))
