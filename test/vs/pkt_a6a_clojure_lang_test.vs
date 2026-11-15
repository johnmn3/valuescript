(ns pkt-a6a-clojure-lang-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [clojure.lang.Murmur3]
            [clojure.lang.Util]
            [clojure.lang.RT]
            [clojure.lang.Keyword]
            [clojure.lang.Symbol]
            [clojure.lang.APersistentVector]
            [clojure.lang.APersistentMap]
            [clojure.lang.APersistentSet]
            [clojure.lang.ASeq]
            [clojure.lang.AFn]
            [clojure.lang.MapEntry]))

;; UP1 packet A6a — clojure.lang (vs/src/clojure/lang/*.vs) under the contract test/up1-conformance/A6-CONTRACT.md:
;; Murmur3 / Util hashing (the algorithm exactly), Keyword / Symbol statics and methods, RT/classForName, and the
;; clojure.lang + java.util methods and supers of ValueScript's own values. Expectations are the corpus rows' own
;; (suites `murmur3 / statics`, `host-interop / Symbol and Keyword statics`, `host-interop / proven keyword
;; target`, `host-interop / unhinted receiver guard`, `reflect / RT statics`, `typed-throws / collections`).

(deftest murmur3-statics
  (is (= [0 1871679806 1343918321 1118836419 -1952648160 736442005 439094965 -1640530378]
         [(clojure.lang.Murmur3/hashLong 0) (clojure.lang.Murmur3/hashLong 42) (clojure.lang.Murmur3/hashInt 7)
          (clojure.lang.Murmur3/hashUnencodedChars "abc") (clojure.lang.Murmur3/mixCollHash 100 3)
          (clojure.lang.Murmur3/hashOrdered [1 2 3]) (clojure.lang.Murmur3/hashUnordered [1 2 3])
          (clojure.lang.Util/hashCombine 17 42)]))
  (testing "Clojure's hash of each kind, and Java's hashCode of a List / Map"
    (is (= [-2123407586 156247261 460223544 0 1073217536]
           [(clojure.lang.Util/hasheq :a) (clojure.lang.Util/hasheq [1 2]) (clojure.lang.Util/hasheq #{1 2})
            (clojure.lang.Util/hasheq nil) (clojure.lang.Util/hasheq 1.5)]))
    (is (= [994 -2123407586 -2123407585] [(i/invoke [1 2] "hashCode") (i/invoke :a "hashCode") (i/invoke {:a 1} "hashCode")]))))

(deftest symbol-and-keyword-statics
  (is (= [["a" "b"] [nil "b"] ["n" "b"] [nil "c"] ["a" "b/c"]]
         (mapv (fn [s] [(namespace s) (name s)])
               [(clojure.lang.Symbol/intern "a/b") (clojure.lang.Symbol/intern nil "b") (clojure.lang.Symbol/intern "n" "b")
                (clojure.lang.Symbol/create "c") (clojure.lang.Symbol/intern "a/b/c")])))
  (is (= [true true] [(= (quote a/b) (clojure.lang.Symbol/intern "a/b")) (= (quote b) (clojure.lang.Symbol/intern nil "b"))]))
  (is (= [[nil "k"] ["n" "k"] ["n" "k"] ["n" "k"] [nil "k"]]
         (mapv (fn [k] [(namespace k) (name k)])
               [(clojure.lang.Keyword/intern "k") (clojure.lang.Keyword/intern "n" "k") (clojure.lang.Keyword/intern (quote n/k))
                (clojure.lang.Keyword/intern "n/k") (clojure.lang.Keyword/intern nil "k")])))
  (is (= [true true] [(identical? :k (clojure.lang.Keyword/intern "k")) (identical? :n/k (clojure.lang.Keyword/intern "n" "k"))]))
  (is (= :kf-yes (clojure.lang.Keyword/find "kf-yes"))))

(deftest keyword-and-symbol-methods
  (is (= (quote ns/qual) (i/invoke :ns/qual "sym")))
  (is (= [(quote x/y) "y" "x"] (let [k :x/y] [(i/invoke k "sym") (i/invoke k "getName") (i/invoke k "getNamespace")])))
  (is (nil? (i/invoke (first [:b]) "getNamespace")))
  (is (= ":a/b" (i/invoke (first [:a/b]) "toString")))
  (is (= ["b" "a" 7] [(i/invoke (quote a/b) "getName") (i/invoke (quote a/b) "getNamespace") (i/invoke :a "invoke" {:a 7})])))

(deftest rt-statics
  (is (= "java.lang.String" (i/invoke (clojure.lang.RT/classForName "java.lang.String") "getName")))
  (is (= "java.lang.ClassNotFoundException" (try (clojure.lang.RT/classForName "no.such.Cls") (catch :default e (i/class-name-of e)))))
  (is (= "clojure.lang.IObj" (i/invoke (clojure.lang.RT/classForNameNonLoading "clojure.lang.IObj") "getName"))))

(deftest collection-methods
  (is (= [3 2 :nf 1 :d true [1 2] 2]
         [(i/invoke [1 2 3] "count") (i/invoke [1 2 3] "nth" 1) (i/invoke [1 2 3] "nth" 9 :nf) (i/invoke [1 2 3] "get" 0)
          (i/invoke [1 2 3] "valAt" 5 :d) (i/invoke [1 2 3] "containsKey" 2) (i/invoke [1 2 3] "entryAt" 1) (i/invoke [1 2] "size")]))
  (is (= ["java.lang.IndexOutOfBoundsException" "Index 3 out of bounds for length 1"]
         (try (i/invoke [1] "get" 3) (catch :default e [(i/class-name-of e) (ex-message e)]))))
  (is (= [:a 1 "[1 2]" -1] [(i/invoke (first {:a 1}) "getKey") (i/invoke (first {:a 1}) "getValue")
                            (i/invoke [1 2] "toString") (i/invoke [1 2] "compareTo" [1 3])]))
  (is (= [1 nil true true [:a 1] 1 #{:a} "{:a 1}"]
         [(i/invoke {:a 1} "valAt" :a) (i/invoke {:a 1} "get" :b) (i/invoke {:a 1} "containsKey" :a) (i/invoke {:a 1} "containsValue" 1)
          (i/invoke {:a 1} "entryAt" :a) (i/invoke {:a 1} "count") (i/invoke {:a 1} "keySet") (i/invoke {:a 1} "toString")]))
  (is (= [true 2 #{2} 1 (list 2) 2 2 true]
         [(i/invoke #{1 2} "contains" 1) (i/invoke #{1 2} "count") (i/invoke #{1 2} "disjoin" 1) (i/invoke (list 1 2) "first")
          (i/invoke (list 1 2) "next") (i/invoke (map inc [1 2]) "first") (i/invoke (map inc [1 2]) "count") (i/invoke (list) "isEmpty")]))
  (testing "an iterator; past its end java.util.NoSuchElementException"
    (let [it (i/invoke [1 2] "iterator")
          a (i/invoke it "hasNext") b (i/invoke it "next") c (i/invoke it "next") d (i/invoke it "hasNext")
          e (try (i/invoke it "next") (catch :default x (i/class-name-of x)))]
      (is (= [true 1 2 false "java.util.NoSuchElementException"] [a b c d e]))))
  (testing "the iterator of each of ValueScript's collections (A6c's ask; row c5908: past the end of [])"
    (let [drain (fn [c] (let [it (i/invoke c "iterator")]
                          (loop [acc []] (if (i/invoke it "hasNext") (recur (conj acc (i/invoke it "next"))) acc))))]
      (is (= [[1 2] [[:a 1]] [3] [4 5] [2 3] []]
             [(drain [1 2]) (drain {:a 1}) (drain #{3}) (drain (list 4 5)) (drain (map inc [1 2])) (drain (list))])))
    (is (= "java.util.NoSuchElementException"
           (try (i/invoke (i/invoke [] "iterator") "next") (catch :default x (i/class-name-of x)))))
    (is (true? (i/instance-of? "java.util.Iterator" (i/invoke [] "iterator")))))
  (testing "the empty list's own class"
    (is (= [true 0 nil nil] [(i/invoke (list) "isEmpty") (i/invoke (list) "count") (i/invoke (list) "first") (i/invoke (list) "peek")]))
    (is (= ["java.lang.IllegalStateException" "Can't pop empty list"]
           (try (i/invoke (list) "pop") (catch :default x [(i/class-name-of x) (ex-message x)])))))
  (testing "IFn"
    (is (= [2 6 1 7 6 -1 9] [(i/invoke inc "invoke" 1) (i/invoke [5 6] "invoke" 1) (i/invoke {:a 1} "invoke" :a)
                             (i/invoke :a "invoke" {:a 7}) (i/invoke + "applyTo" [1 2 3]) (i/invoke < "compare" 1 2)
                             (i/invoke (fn [] 9) "call")]))))

(deftest value-class-supers
  (is (= [true true true true true true true true true true]
         [(i/instance-of? "clojure.lang.IPersistentVector" [1]) (i/instance-of? "java.util.List" [1])
          (i/instance-of? "clojure.lang.Counted" [1]) (i/instance-of? "java.util.Map" {}) (i/instance-of? "clojure.lang.ISeq" (list 1))
          (i/instance-of? "clojure.lang.Sequential" (map inc [1])) (i/instance-of? "clojure.lang.IFn" [1]) (i/instance-of? "java.util.Set" #{})
          (i/instance-of? "clojure.lang.IObj" [1]) (i/instance-of? "clojure.lang.IMeta" {})]))
  (is (= [[:k :v] [1 2]] [(i/construct "clojure.lang.MapEntry" :k :v) (clojure.lang.MapEntry/create 1 2)])))
