;; java_collection_value_test.vs: TWO PLACES THAT STILL DO NOT ASK A JAVA COLLECTION'S CLASS. The rest of Clojure's functions
;; over a java.util collection answer as Clojure does (test/vs/host_collections_test.vs, where these two stood at first).
;; 1. A keyword or a symbol handed over as a value and called on a java.util.Map reads nil: (map :a [m]), ((identity :a) m).
;;    Written in place, (:a m), it is right. The kernel's call of a value ($leg_W2, program_runtime.vs) reads the argument
;;    with core's raw -c2-get3, which sees the object's own fields; prog--get--2 asks the class (its valAt).
;; 2. (= {:a 1} m), Clojure's own collection first, is false in a program that carries the class clojure.lang.APersistentMap;
;;    the java.util.Map first, and either order in any other program, is true. The same for a vector and a list
;;    (APersistentVector), a set and a java.util.Set (APersistentSet). vs.interop's hook " vs-jequiv" asks the left side's
;;    class first, and the equiv registered there, (= this o), compares structure, so its "no" ends the question before the
;;    Java side is asked. Clojure's own classes take a java.util collection themselves (APersistentMap.equiv).
;; MEASURED 2026-12-26 on a probe pair of the source: 1 passed (the classes are there), 4 failed; Clojure 1.12.0: 5 passed.
;; All four were wrong before the change that host_collections_test.vs came with, as every read of such a collection was.
;; gaps: HI-JCOLL-1 HI-JCOLL-2
(ns java-collection-value-test
  (:import [clojure.lang APersistentMap APersistentSet APersistentVector])
  (:require [clojure.test :refer [deftest is]]))

(defn al [& xs] (let [a (java.util.ArrayList.)] (doseq [x xs] (.add a x)) a))
(defn hs [& xs] (let [s (java.util.HashSet.)] (doseq [x xs] (.add s x)) s))
(defn hm [& kvs] (let [m (java.util.HashMap.)] (doseq [[k v] (partition 2 kvs)] (.put m k v)) m))

(deftest a-keyword-as-a-value-reads-a-java-map
  (is (= [1 3] (map :a [(hm :a 1) (hm :a 3)]))))

(deftest clojures-own-first-equals-a-java-collection
  (is (= [true true true] [(instance? APersistentMap {:a 1}) (instance? APersistentVector [1]) (instance? APersistentSet #{1})])
      "this program carries the three classes")
  (is (= [true true] [(= {:a 1} (hm :a 1)) (= (hm :a 1) {:a 1})]))
  (is (= [true true] [(= [1 2 3] (al 1 2 3)) (= (al 1 2 3) [1 2 3])]))
  (is (= [true true] [(= #{1 2} (hs 1 2)) (= (hs 1 2) #{1 2})])))
