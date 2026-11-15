(ns compiler-bugs-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Bug 1: IFn dispatch — vectors, maps, sets, keywords as callable
(deftest bug1-ifn-dispatch
  (testing "vectors are callable with an index"
    (let [v [10 20 30]]
      (is (= 20 (v 1)) "vector called with index")
      (is (= 10 ([10 20 30] 0)) "literal vector callable")))
  (testing "maps are callable with a key"
    (let [m {:a 1 :b 2}]
      (is (= 1 (m :a)) "map called with keyword key")))
  (testing "local named 'rest' shadows core/rest"
    (let [rest [1 2 3]]
      (is (= 1 (rest 0)) "local vector called as fn with index")))
  (testing "let-bound function is directly callable"
    (let [f (fn [x] (* x 2))]
      (is (= 10 (f 5)) "let-bound fn is called directly"))))

;; Bug 2: extend-type + defprotocol field access with (.-field this)
(defprotocol IFoo
  (-get-length [t]))

(deftype MyType [length])

(extend-type MyType
  IFoo
  (-get-length [this] (.-length this)))

(deftest bug2-extend-type-field-access
  (testing "field access should work on deftype inside extend-type"
    (let [obj (MyType. 42)]
      (is (= 42 (.-length obj)) "direct field access works")
      (is (= 42 (-get-length obj)) "protocol dispatch works"))))

;; Bug 3: count as first-class function argument
(deftest bug3-count-first-class
  (testing "count should work as argument to map"
    (is (= '(5 5) (map count ["hello" "world"]))
        "count passed to map should count strings")))

;; Bug 4: (.-field obj) on maps
(deftest bug4-field-access-on-maps
  (testing "(.-foo obj) should work on maps like (:foo obj)"
    (let [m {:foo 42 :bar "hello"}]
      (is (= 42 (:foo m)) "keyword access works")
      (is (= 42 (.-foo m)) "field access on map works")
      (is (= "hello" (.-bar m)) "field access on map for string value"))))

;; Bug 5: -> threading into functions with many args
(defn my-fn [a b c d e]
  [a b c d e])

(deftest bug5-thread-first-many-args
  (testing "-> should thread into functions with many args"
    (is (= [[] 1 2 3 4] (-> [] (my-fn 1 2 3 4)))
        "-> inserts as first arg with 4 additional args")))
