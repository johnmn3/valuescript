(ns pkt-b2-catchable-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet B2, the remaining catchable-error sites (test/up1-conformance/WORK-ITEMS.md, WAT-REPORT.md). A program
;; that hands `first` a number or a boolean reached the kept member coll-first-rest, whose `(throw (js/TypeError. …))`
;; is the frozen pair's bare `unreachable` — a trap no `try` catches; it raises Clojure's IllegalArgumentException now,
;; as `seq` refuses the same value. (B2's other half names the trips that wrote `?` and the C6 wall's — a trip is no
;; raise, so no `try` here can observe it; WAT-REPORT.md has the probes.) Operands go through `id` so no compile-time
;; fold sees a constant.

(defn- thrown
  "the value f throws, or :no-throw"
  [f]
  (try (f) :no-throw (catch :default e e)))

(defn- cls [f] (:vs-type (thrown f)))
(defn- msg [f] (ex-message (thrown f)))

(defn- id [x] x)

(deftest first-of-a-value-no-seq-is-made-of-raises
  (testing "a number, a boolean: Clojure's IllegalArgumentException, the message seq's"
    (is (= "java.lang.IllegalArgumentException" (cls #(first (id 42)))))
    (is (= "Don't know how to create ISeq from: java.lang.Long" (msg #(first (id 42)))))
    (is (= (msg #(seq (id 42))) (msg #(first (id 42)))))
    (is (= "java.lang.IllegalArgumentException" (cls #(first (id 1.5)))))
    (is (= "java.lang.IllegalArgumentException" (cls #(first (id true)))))
    (is (= "Don't know how to create ISeq from: java.lang.Boolean" (msg #(first (id false))))))
  (testing "through ffirst"
    (is (= "java.lang.IllegalArgumentException" (cls #(ffirst (id 42)))))
    (is (= "java.lang.IllegalArgumentException" (cls #(ffirst [(id 42)])))))
  (testing "a catch by class takes it"
    (is (= :iae (try (first (id 42)) (catch IllegalArgumentException e :iae))))
    (is (= :rte (try (first (id true)) (catch RuntimeException e :rte)))))
  (testing "the seqables still answer"
    (is (nil? (first (id nil))))
    (is (= 1 (first (id [1 2]))))
    (is (= 1 (first (id '(1 2)))))
    (is (= "a" (str (first (id "abc")))))
    (is (= [:a 1] (first (id {:a 1}))))
    (is (= 1 (ffirst (id [[1 2]]))))
    (is (nil? (first (id []))))))
