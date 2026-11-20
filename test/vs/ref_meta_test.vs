(ns ref-meta-test
  "meta / reset-meta! / alter-meta! on references, as Clojure 1.12.0 (clojure.lang.IReference).

   A namespace is a reference (clojure.lang.Namespace extends AReference): its meta starts nil, reset-meta! and
   alter-meta! replace it and answer the new map. Anything that is no reference refuses as Clojure's IReference cast
   does — nil a NullPointerException, else a ClassCastException — before alter-meta!'s f runs; a new meta that is no
   map refuses as the IPersistentMap cast. Every expectation is JVM Clojure 1.12.0's answer to the same form.

   MEASURED before (2026-11-20, pair 0dd582b0): reset-meta! and alter-meta! of a namespace threw the bare STRING
   \"reset-meta!: not a reference\" — which (catch Throwable e …) does not catch — and (meta ns) was nil always."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- thrown-class [f]
  (try (f) nil (catch Throwable e (.getName (class e)))))

(deftest a-namespace-holds-meta
  (let [n (create-ns 'ref-meta-test.a)]
    (testing "nil until set"
      (is (nil? (meta n))))
    (testing "reset-meta! answers and stores the new map"
      (is (= {:doc "d"} (reset-meta! n {:doc "d"})))
      (is (= {:doc "d"} (meta (find-ns 'ref-meta-test.a)))))
    (testing "alter-meta! applies f to the current map"
      (is (= {:doc "d" :author "x"} (alter-meta! n assoc :author "x")))
      (is (= {:doc "d" :author "x" :a 1 :b 2} (alter-meta! n assoc :a 1 :b 2)))
      (is (= {:doc "d" :author "x" :a 1 :b 2} (meta n))))
    (testing "reset to nil"
      (is (nil? (reset-meta! n nil)))
      (is (nil? (meta n))))))

(deftest vars-and-atoms-are-unchanged
  (is (= {:q 1} (alter-meta! (atom 1) assoc :q 1)))
  (let [v (intern *ns* 'ref-meta-v 1)]
    (is (= :z (:tag (reset-meta! v {:tag :z}))))))

(deftest no-reference-refuses
  (is (= "java.lang.ClassCastException" (thrown-class #(reset-meta! [1] {}))))
  (is (= "java.lang.ClassCastException" (thrown-class #(alter-meta! [1] assoc :a 1))))
  (is (= "java.lang.ClassCastException" (thrown-class #(alter-meta! :k assoc :a 1))))
  (is (= "java.lang.NullPointerException" (thrown-class #(reset-meta! nil {}))))
  (testing "the refusal is a Throwable: catch sees it"
    (is (= :caught (try (reset-meta! [1] {}) (catch Throwable _ :caught)))))
  (testing "alter-meta! refuses before f runs"
    (let [n (atom 0)]
      (try (alter-meta! [1] (fn [m] (swap! n inc) m)) (catch Throwable _ nil))
      (is (= 0 @n))))
  (testing "a new meta that is no map"
    (is (= "java.lang.ClassCastException" (thrown-class #(reset-meta! (create-ns 'ref-meta-test.b) [1 2]))))))
