(ns fin-u12-map-entries-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 12 — a map entry is a MapEntry, no plain vector (program-runtime $ment / $mentp; core.vs key, val,
;; map-entry?, find; vs.interop class-name-of). Every expectation is JVM Clojure 1.12.0's, read on the work's box.
;; Before (MEASURED on the UP1 final collation's builder, 570ba338): (key [:a 1]) :a, (map-entry? (first {:a 1})) false.

(deftest fu12-entries-are-their-own-kind
  (is (map-entry? (first {:a 1})))
  (is (map-entry? (find {:a 1} :a)))
  (is (map-entry? (find [5 6] 1)))
  (is (not (map-entry? [:a 1])))
  (is (= "clojure.lang.MapEntry" (.getName (class (first {:a 1})))))
  (is (= "clojure.lang.MapEntry" (.getName (class (second (seq {:a 1 :b 2}))))))
  (is (= "clojure.lang.MapEntry" (.getName (class (first (map identity {:a 1}))))))
  (is (= "clojure.lang.MapEntry" (.getName (class (first (into [] {:a 1}))))))
  (is (= "clojure.lang.PersistentVector" (.getName (class (first (reduce-kv (fn [a k v] (conj a [k v])) [] {:a 1})))))))

(deftest fu12-key-and-val
  (is (= :a (key (first {:a 1}))))
  (is (= 1 (val (first {:a 1}))))
  (is (= 6 (val (find [5 6] 1))))
  (is (nil? (key (first {nil 1}))))
  (is (thrown? ClassCastException (key [:a 1])))
  (is (thrown? ClassCastException (val [:a 1])))
  (is (thrown? ClassCastException (vec (keys [[:a 1]]))))
  (is (= [:a :b] (vec (keys (seq {:a 1 :b 2}))))))

(deftest fu12-an-entry-is-a-vector
  (let [e (first {:a 1})]
    (is (vector? e))
    (is (= [:a 1] e))
    (is (= (hash [:a 1]) (hash e)))
    (is (nil? (meta e)))
    (is (= "[:a 1]" (pr-str e)))
    (is (= "clojure.lang.PersistentVector" (.getName (class (conj e 2)))))
    (is (= "clojure.lang.PersistentVector" (.getName (class (assoc e 0 2)))))
    (is (= "clojure.lang.PersistentVector" (.getName (class (pop e)))))
    (is (thrown? ClassCastException (with-meta e {:m 1})))))

(deftest fu12-cons-is-its-own-class
  (is (= "clojure.lang.Cons" (.getName (class (cons 1 (list 2))))))
  (is (= "clojure.lang.Cons" (.getName (class (cons 1 [2 3])))))
  (is (= "clojure.lang.PersistentList" (.getName (class (cons 1 nil)))))
  (is (counted? (cons 1 nil)))
  (is (not (counted? (cons 1 (list 2)))))
  (is (= [true false false false] [(list? (cons 1 nil)) (list? (cons 1 (list 2))) (list? (cons 1 [2])) (list? (cons 1 []))]))
  (is (seq? (cons 1 [2]))))
