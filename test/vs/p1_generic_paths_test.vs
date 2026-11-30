(ns p1-generic-paths-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Wave 8 P1 (M5, the generic paths): the three doors this unit opens keep Clojure's answers. Every assertion holds on
;; JVM Clojure 1.12.
;;  - (= x :k) / (not= x :k) of a keyword literal is identity first (analyzer.vs kw-eq-call?): a keyword against a
;;    keyword, a keyword read out of a list or a map, and every value that is no keyword.
;;  - (:k m) / (get m :k) of a keyword over a plain map or a record is the kernel's one probe (core.vs prog-h-kw-door?);
;;    a deftype's ILookup still answers through its valAt, and every other collection keeps its path.
;;  - a multimethod call whose dispatch value is a key of its methods, with no preference recorded, is that key's
;;    method (core.vs prog-h-mm-dispatch's exact door); hierarchy, :default, prefers, zero and several args unchanged.

(defrecord R [a b])
(deftype L [m]
  clojure.lang.ILookup
  (valAt [_ k] (if (= k :a) :from-valAt (get m k)))
  (valAt [_ k nf] (if (= k :a) :from-valAt (get m k nf))))

(deftest keyword-literal-equality
  (testing "a keyword against a keyword"
    (is (= :a :a))
    (is (not (= :a :b)))
    (is (= (keyword "a") :a))
    (is (= :a (keyword "a")))
    (is (= (keyword "x" "a") :x/a))
    (is (not (= :x/a :a)))
    (is (not= :a :b))
    (is (not (not= :a (keyword "a")))))
  (testing "a keyword read out of a collection"
    (is (= (first '(:a :b)) :a))
    (is (= (second [:z :a]) :a))
    (is (= :a (get {:k :a} :k)))
    (is (= (key (first {:a 1})) :a)))
  (testing "every value that is no keyword"
    (is (false? (= nil :a)))
    (is (false? (= :a nil)))
    (is (false? (= "a" :a)))
    (is (false? (= :a ":a")))
    (is (false? (= 'a :a)))
    (is (false? (= :a [:a])))
    (is (false? (= {:a 1} :a)))
    (is (false? (= 1 :a)))
    (is (false? (= :a true)))
    (is (true? (not= :a "a"))))
  (testing "the operands run once, in order"
    (let [log (atom [])]
      (is (= (do (swap! log conj 1) :a) (do (swap! log conj 2) :a)))
      (is (= [1 2] @log)))))

(deftest keyword-lookup-door
  (testing "a plain map"
    (let [m {:a 1 :b 2 :c 3}]
      (is (= 2 (:b m)))
      (is (= 2 (get m :b)))
      (is (nil? (:z m)))
      (is (= 9 (:z m 9)))
      (is (= 9 (get m :z 9)))
      (is (nil? (get {:b nil} :b 7)))
      (is (= 5 (:k (assoc m :k 5))))
      (is (nil? (:a (dissoc m :a))))
      (is (= 1 (:x/a {:x/a 1})))
      (is (nil? (:a {:x/a 1})))
      (is (= 3 (get (zipmap (map #(keyword (str "k" %)) (range 100)) (range 100)) :k3)))))
  (testing "a record: its fields and its keys past them"
    (let [r (R. 5 2)]
      (is (= 5 (:a r)))
      (is (= 2 (get r :b)))
      (is (nil? (:c r)))
      (is (= 7 (:c r 7)))
      (is (= 3 (:c (assoc r :c 3))))
      (is (= 6 (:a (assoc r :a 6))))
      (is (= 4 (:c (map->R {:a 1 :b 2 :c 4}))))))
  (testing "a deftype's ILookup answers through its valAt"
    (let [l (L. {:a 1 :b 2})]
      (is (= :from-valAt (:a l)))
      (is (= :from-valAt (get l :a)))
      (is (= 2 (:b l)))
      (is (= 8 (get l :z 8)))))
  (testing "the other collections and nil"
    (is (nil? (:a nil)))
    (is (= 1 (:a (sorted-map :a 1 :b 2))))
    (is (= 1 (:a (array-map :a 1))))
    (is (= :a (:a #{:a :b})))
    (is (nil? (:a [1 2])))
    (is (nil? (:a "abc")))
    (is (= 1 (get {"a" 1} "a")))
    (is (= 2 (get {1 2} 1)))))

(defmulti kind-of :kind)
(defmethod kind-of :a [x] 1)
(defmethod kind-of :b [x] 2)
(defmethod kind-of :default [x] :dflt)

(defmulti pair-of (fn [x y] [(:kind x) y]))
(defmethod pair-of [:a 1] [x y] :a1)
(defmethod pair-of :default [x y] :other)

(defmulti zero-arg (fn [] :only))
(defmethod zero-arg :only [] :z)

(derive ::child ::parent)
(defmulti by-isa identity)
(defmethod by-isa ::parent [x] :parent)
(defmethod by-isa ::exact [x] :exact)

(defmulti ambiguous identity)
(derive ::c ::p1)
(derive ::c ::p2)
(defmethod ambiguous ::p1 [x] :p1)
(defmethod ambiguous ::p2 [x] :p2)

(defmulti no-default identity)
(defmethod no-default 1 [x] :one)

(deftest multimethod-exact-door
  (testing "exact keys"
    (is (= 1 (kind-of {:kind :a})))
    (is (= 2 (kind-of {:kind :b})))
    (is (= [1 2 1 2] (mapv kind-of [{:kind :a} {:kind :b} {:kind :a} {:kind :b}]))))
  (testing ":default"
    (is (= :dflt (kind-of {:kind :c})))
    (is (= :dflt (kind-of {}))))
  (testing "several args and none"
    (is (= :a1 (pair-of {:kind :a} 1)))
    (is (= :other (pair-of {:kind :a} 2)))
    (is (= :z (zero-arg))))
  (testing "the hierarchy"
    (is (= :exact (by-isa ::exact)))
    (is (= :parent (by-isa ::child)))
    (is (= :parent (by-isa ::parent))))
  (testing "a method added after a call is seen"
    (is (= :dflt (kind-of {:kind :late})))
    (defmethod kind-of :late [x] :late)
    (is (= :late (kind-of {:kind :late}))))
  (testing "prefers"
    (is (thrown? IllegalArgumentException (ambiguous ::c)))
    (prefer-method ambiguous ::p1 ::p2)
    (is (= :p1 (ambiguous ::c)))
    (is (= :p1 (ambiguous ::p1))))
  (testing "no method"
    (is (= :one (no-default 1)))
    (is (thrown-with-msg? IllegalArgumentException #"No method in multimethod 'no-default' for dispatch value: 2"
          (no-default 2)))))
