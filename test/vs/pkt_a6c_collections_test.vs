(ns pkt-a6c-collections-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.ArrayList]
            [java.util.LinkedList]
            [java.util.HashSet]
            [java.util.TreeSet]
            [java.util.TreeMap]
            [java.util.HashMap]
            [java.util.LinkedHashMap]))

;; UP1 A6c — the java.util collection shims (AbstractList / AbstractSet / AbstractMap and their classes) under
;; A6-CONTRACT.md: mutable instances (state in an atom), the JDK's messages and orders. Rows: c5709 / c5722
;; ((java.util.List/.size (java.util.ArrayList. [1 2 3])) is 3) and c6296 (ArrayList get out of range).

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c))
  ([o m a b c d] (i/invoke o m a b c d)))

(deftest corpus-rows
  (is (= 3 (inv (i/construct "java.util.ArrayList" [1 2 3]) "size")))
  (is (= ["java.lang.IndexOutOfBoundsException" "Index 3 out of bounds for length 0"]
         (try (inv (i/construct "java.util.ArrayList") "get" 3) (catch :default e [(i/class-name-of e) (ex-message e)])))))

(deftest array-list
  (let [al (i/construct "java.util.ArrayList")]
    (is (= [true true nil "[z, a, b]" "a" "a" 2 true]
           [(inv al "add" "a") (inv al "add" "b") (inv al "add" 0 "z") (inv al "toString") (inv al "get" 1)
            (inv al "set" 1 "A") (inv al "indexOf" "b") (inv al "contains" "z")]))
    (testing "an integer to remove is an index, anything else an element"
      (is (= ["z" true "[A]" 1 true] [(inv al "remove" 0) (inv al "remove" "b") (inv al "toString") (inv al "size")
                                      (inv al "equals" ["A"])]))))
  (let [al (i/construct "java.util.ArrayList" [3 1 2])]
    (inv al "sort" nil)
    (is (= ["[1, 2, 3]" "[2, 3]" "Index: 9, Size: 3"]
           [(inv al "toString") (inv (inv al "subList" 1 3) "toString") (try (inv al "add" 9 1) (catch :default e (ex-message e)))]))
    (is (= [true "[1, 2, 3, 7, 8]" true "[1, 2, 3]"]
           [(inv al "addAll" [7 8]) (inv al "toString") (inv al "removeIf" (fn [x] (> x 5))) (inv al "toString")]))
    (let [it (inv al "iterator")]
      (is (= [true 1 2 3 false "java.util.NoSuchElementException"]
             (vector (inv it "hasNext") (inv it "next") (inv it "next") (inv it "next") (inv it "hasNext")
                     (try (inv it "next") (catch :default e (i/class-name-of e))))))))
  (testing "Illegal Capacity"
    (is (= "Illegal Capacity: -1" (try (i/construct "java.util.ArrayList" -1) (catch :default e (ex-message e)))))))

(deftest linked-list
  (let [ll (i/construct "java.util.LinkedList" [1 2])]
    (is (= [nil true "[0, 1, 2, 3]" 0 3 1 "[1, 2]" "Index: 5, Size: 2"]
           (vector (inv ll "push" 0) (inv ll "offer" 3) (inv ll "toString") (inv ll "pop") (inv ll "pollLast")
                   (inv ll "peekFirst") (inv ll "toString") (try (inv ll "get" 5) (catch :default e (ex-message e))))))))

(deftest sets
  (let [hs (i/construct "java.util.HashSet" [3 1 3 2])]
    (is (= [3 false true true "[1, 2, 4]" true true]
           [(inv hs "size") (inv hs "add" 1) (inv hs "add" 4) (inv hs "remove" 3) (inv hs "toString") (inv hs "contains" 2)
            (inv hs "equals" #{1 2 4})])))
  (let [ts (i/construct "java.util.TreeSet" [5 1 3 9 7])]
    (is (= ["[1, 3, 5, 7, 9]" 1 9 3 5 7 3 "[1, 3]" "[5, 7, 9]" "[9, 7, 5, 3, 1]"]
           [(inv ts "toString") (inv ts "first") (inv ts "last") (inv ts "floor" 4) (inv ts "ceiling" 4) (inv ts "higher" 5)
            (inv ts "lower" 5) (inv (inv ts "headSet" 5) "toString") (inv (inv ts "tailSet" 5) "toString")
            (inv (inv ts "descendingSet") "toString")])))
  (let [ts (i/construct "java.util.TreeSet" (fn [a b] (compare b a)))]
    (inv ts "addAll" ["b" "c" "a"])
    (is (= ["[c, b, a]" "c" "c" "[b, a]"] [(inv ts "toString") (inv ts "first") (inv ts "pollFirst") (inv ts "toString")]))))

(deftest maps
  (let [tm (i/construct "java.util.TreeMap")]
    (doseq [kv [["c" 3] ["a" 1] ["b" 2]]] (inv tm "put" (first kv) (second kv)))
    (is (= ["{a=1, b=2, c=3}" "a" ["c" 3] "b" ["c" 3] "{a=1, b=2}" "{c=3}" "{c=3, b=2, a=1}" ["a" "b" "c"]]
           [(inv tm "toString") (inv tm "firstKey") (inv tm "lastEntry") (inv tm "floorKey" "bb") (inv tm "ceilingEntry" "bb")
            (inv (inv tm "headMap" "c") "toString") (inv (inv tm "tailMap" "b" false) "toString")
            (inv (inv tm "descendingMap") "toString") (inv tm "keySet")]))
    (is (= "java.lang.NullPointerException" (try (inv tm "put" nil 1) (catch :default e (i/class-name-of e))))))
  (let [hm (i/construct "java.util.HashMap" {:a 1})]
    (is (= [nil 1 "{:a=1, :b=2}" [[:a 1] [:b 2]] true "{:a=1, :b=2}"]
           [(inv hm "put" :b 2) (inv hm "get" :a) (inv hm "toString") (inv hm "entrySet") (inv hm "equals" {:a 1 :b 2})
            (inv (i/construct "java.util.LinkedHashMap" hm) "toString")]))
    (is (= [2 nil :none 3] [(inv hm "size") (inv hm "get" :zz) (inv hm "getOrDefault" :zz :none) (inv hm "merge" :a 2 +)]))))

(deftest hierarchy
  (let [al (i/construct "java.util.ArrayList") ll (i/construct "java.util.LinkedList")
        ts (i/construct "java.util.TreeSet") tm (i/construct "java.util.TreeMap")]
    (is (= [true true true true true false]
           [(i/instance-of? "java.util.List" al) (i/instance-of? "java.util.Collection" ts) (i/instance-of? "java.util.Map" tm)
            (i/instance-of? "java.util.SortedMap" tm) (i/instance-of? "java.util.Deque" ll) (i/instance-of? "java.util.RandomAccess" ll)]))))
