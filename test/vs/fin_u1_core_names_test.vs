(ns fin-u1-core-names-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 1 — clojure.core names absent from the roster (core.vs "UP1 FINISH, unit 1"; core_vars.vs; macros.vs
;; while / memfn / pvalues / defstruct; analyzer.vs *clojure-version*). Every expectation is JVM Clojure 1.12.0's, read
;; on the work's box. Before (MEASURED on the UP1 final collation's builder, 570ba338): each name
;; `Unable to resolve symbol: <name> in this context`.

(deftest while-loops-until-false
  (is (= 5 (let [a (atom 0)] (while (< @a 5) (swap! a inc)) @a)))
  (is (nil? (while false 1))))

(deftest clojure-version-is-1-12
  (is (= "1.12.0" (clojure-version)))
  (is (= {:major 1 :minor 12 :incremental 0 :qualifier nil} *clojure-version*)))

(deftest munge-is-compiler-munge
  (is (= ["a_b_QMARK_" "a_b_QMARK_" true "_PLUS__BANG_"] [(munge "a-b?") (str (munge 'a-b?)) (symbol? (munge 'a-b?)) (munge "+!")]))
  (is (= ["_COLON_a_b" "" "1" "a.b_SLASH_c"] [(munge :a-b) (munge nil) (munge 1) (munge "a.b/c")]))
  (is (= [true false] [(= (munge "a?") (munge "a_QMARK_")) (= (munge "a?") (munge "a!"))]))
  (is (= ["a_b_c" "foo_bar" "ok" "a.b_c"] [(namespace-munge "a-b-c") (namespace-munge 'foo-bar) (namespace-munge "ok") (namespace-munge "a.b-c")])))

(deftest test-without-a-test-fn
  (is (= :no-test (test 'foo))))

(deftest futures-are-done-when-made
  (let [f (future 1)]
    (is (true? (future? f)))
    (is (false? (future? 42)))
    (is (true? (future-done? f)))
    (is (false? (future-cancel f)))
    (is (false? (future-cancelled? f))))
  (is (= 42 @(future-call (fn [] 42))))
  (is (thrown? ClassCastException (future-done? 1))))

(deftest pcalls-and-pvalues
  (is (= [1 2] (vec (pcalls (fn [] 1) (fn [] 2)))))
  (is (= [3 7] (vec (pvalues (+ 1 2) (+ 3 4)))))
  (is (= () (pcalls))))

(deftest update-keys-and-vals
  (is (= {"a" 1 "b" 2} (update-keys {:a 1 :b 2} name)))
  (is (= {} (update-keys nil str)))
  (is (= 1 (count (update-keys {:a 1 :b 2} (fn [_] :k)))))
  (is (= {:a 2 :b 3} (update-vals {:a 1 :b 2} inc)))
  (is (= {} (update-vals {} inc)))
  (is (= {:m 1} (meta (update-vals (with-meta {:a 1} {:m 1}) inc))))
  (is (= {:a 3 :b 2} (update-vals (sorted-map :b 1 :a 2) inc))))

(deftest predicates
  (is (= [true false] [(volatile? (volatile! 1)) (volatile? (atom 1))]))
  (is (= [true false true] [(regex? #"\d+") (regex? "\\d+") (regex? (re-pattern "a"))]))
  (is (= [true false] [(transient? (transient [])) (transient? [1 2])]))
  (is (= [false false] [(uri? "http://x") (uri? nil)]))
  (is (= [true true] [(reduced? (ensure-reduced 5)) (reduced? (ensure-reduced (reduced 5)))]))
  (is (false? (map-entry? [:a 1]))))

(deftest seq-fns
  (is (= [[2 4] [5 6]] (split-with even? [2 4 5 6])))
  (is (= [[1 2] [3 4 1]] (split-with (fn [x] (< x 3)) [1 2 3 4 1])))
  (is (= [:x :x :x] (replicate 3 :x)))
  (is (= 6 (let [a (atom 0)] (run! (fn [x] (swap! a + x)) [1 2 3]) @a)))
  (is (= 1 (let [c (atom 0)] (run! (fn [x] (swap! c inc) (reduced x)) [1 2 3]) @c)))
  (is (= [1 2 3] (sort (comparator <) [3 1 2])))
  (is (= [3 2 1] (sort (comparator >) [3 1 2]))))

(deftest partitionv-family
  (is (= [[1 2] [3 4]] (partitionv 2 [1 2 3 4 5])))
  (is (true? (every? vector? (partitionv 2 [1 2 3 4]))))
  (is (= [[1 2] [3 :p]] (partitionv 2 2 [:p] [1 2 3])))
  (is (= [[1 2 3] [4 :a]] (partitionv 3 3 [:a] [1 2 3 4])))
  (is (= [[0 1] [3 4]] (partitionv 2 3 (range 7))))
  (is (= [[1 2] [3]] (partitionv-all 2 [1 2 3])))
  (is (= [[1 2] [3]] (into [] (partitionv-all 2) [1 2 3])))
  (is (= [[0 1] [3 4]] (partitionv-all 2 3 (range 6))))
  (is (= [[1 2] [3 4]] (splitv-at 2 [1 2 3 4])))
  (is (= [[1 2] []] (splitv-at 5 [1 2])))
  (is (vector? (first (splitv-at 2 [1 2 3])))))

(deftest eduction-constructor
  (is (= [2 3] (vec (->Eduction (map inc) [1 2])))))

(deftest proxies-and-iterators-are-refused-as-the-jvm-refuses
  (is (thrown? NullPointerException (init-proxy nil {})))
  (is (thrown? NullPointerException (update-proxy nil {})))
  (is (thrown? ClassCastException (iterator-seq [1 2]))))

(deftest seque-is-the-seq
  (is (= [1 2] (seque [1 2])))
  (is (= [0 1 2] (take 3 (seque (range))))))

(deftest destructuring-helpers
  (is (= {:a 1} (seq-to-map-for-destructuring '(:a 1))))
  (is (= {:b 2} (seq-to-map-for-destructuring (list {:b 2}))))
  (is (= {:a 1 :b 2} (seq-to-map-for-destructuring (list :a 1 {:b 2}))))
  (is (= {} (seq-to-map-for-destructuring nil)))
  (is (thrown? IllegalArgumentException (seq-to-map-for-destructuring (list :a 1 :b))))
  (is (= '[a 1 b 2] (destructure '[a 1 b 2])))
  (is (= 6 (count (destructure '[[a b] x]))))
  (is (= 14 (count (destructure '[[a & r :as all] x]))))
  (is (thrown? Exception (destructure '[1 2]))))

(defstruct fin-u1-sx :a :b)
(deftest structmaps
  (is (= [{:a 1 :b 2} {:a 1 :b 2} {:a 1 :b nil}] [(struct-map fin-u1-sx :a 1 :b 2) (struct fin-u1-sx 1 2) (struct-map fin-u1-sx :a 1)]))
  (is (= 2 ((accessor fin-u1-sx :b) (struct fin-u1-sx 1 2))))
  (is (thrown? IllegalArgumentException (struct fin-u1-sx 1 2 3))))

(deftest memfn-calls-the-method
  (is (= 2 ((memfn indexOf needle) "hello" "l")))
  (is (= 1 ((memfn lastIndexOf needle) "hello" "e"))))

(deftest requiring-resolve-refuses-an-unqualified-symbol
  (is (thrown? IllegalArgumentException (requiring-resolve 'unqualified))))

;; xml-seq (core.vs prog--xml-seq--1). Before (MEASURED on the b9 builder): "Unable to resolve symbol: xml-seq".
(deftest fu1-xml-seq
  (is (= 1 (count (xml-seq {:tag :a :content []}))))
  (is (= 2 (count (xml-seq {:tag :a :content [{:tag :b :content []}]}))))
  (is (= [:a :b "t" :c] (map #(if (string? %) % (:tag %)) (xml-seq {:tag :a :content [{:tag :b :content ["t"]} {:tag :c}]})))))
