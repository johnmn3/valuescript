(ns pkt-a6c-immutable-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.Optional]
            [java.util.List]
            [java.util.Set]
            [java.util.Map]
            [java.util.ArrayList]
            [java.util.HashMap]))

;; UP1 A6c — java.util.Optional and the List / Set / Map statics (the JDK's immutable collections answered as
;; ValueScript's own immutable values) under A6-CONTRACT.md. Expected values are the JDK's.

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c))
  ([o m a b c d] (i/invoke o m a b c d)))

(deftest optionals
  (let [o (java.util.Optional/of 5) e (java.util.Optional/empty)]
    (is (= [true 5 "Optional[5]" "Optional.empty" true 7 6 false 5]
           [(inv o "isPresent") (inv o "get") (inv o "toString") (inv e "toString") (inv e "isEmpty") (inv e "orElse" 7)
            (inv (inv o "map" inc) "get") (inv (inv o "filter" even?) "isPresent") (inv o "orElseGet" (fn [] 0))]))
    (is (= ["java.util.NoSuchElementException" "No value present"]
           (try (inv e "get") (catch :default x [(i/class-name-of x) (ex-message x)]))))
    (is (= "java.lang.NullPointerException" (try (java.util.Optional/of nil) (catch :default x (i/class-name-of x)))))
    (is (= [true true 1 10]
           [(= (java.util.Optional/of 5) o) (= e (java.util.Optional/ofNullable nil))
            (inv (inv e "or" (fn [] (java.util.Optional/of 1))) "get")
            (inv (inv o "flatMap" (fn [x] (java.util.Optional/of (* x 2)))) "get")]))))

(deftest immutable-collections
  (is (= [[1 2 3] [4 5] []] [(java.util.List/of 1 2 3) (java.util.List/of [4 5]) (java.util.List/of)]))
  (is (= "java.lang.NullPointerException" (try (java.util.List/of 1 nil) (catch :default e (i/class-name-of e)))))
  (is (= [7 8] (java.util.List/copyOf (i/construct "java.util.ArrayList" [7 8]))))
  (is (= #{1 2 3} (java.util.Set/of 1 2 3)))
  (is (= "duplicate element: 1" (try (java.util.Set/of 1 1) (catch :default e (ex-message e)))))
  (is (= {"a" 1 "b" 2} (java.util.Map/of "a" 1 "b" 2)))
  (is (= "duplicate key: a" (try (java.util.Map/of "a" 1 "a" 2) (catch :default e (ex-message e)))))
  (is (= [[:k :v] {:a 1 :b 2}] [(java.util.Map/entry :k :v) (java.util.Map/ofEntries [:a 1] [:b 2])]))
  (is (= {:x 1} (java.util.Map/copyOf (doto (i/construct "java.util.HashMap") (inv "put" :x 1))))))
