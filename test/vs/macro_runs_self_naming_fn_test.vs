(ns macro-runs-self-naming-fn-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A local fn that names itself and closes over other values, run while a macro expands. Each time it reaches its own
;; name it is made again from its captures, and the maker took the function's NAME for its id when the function came from
;; THE SESSION (a kernel's own functions have an id there): the call found no function. MEASURED before (dev image of
;; 39d718bdcf482a71): self-1 to self-5 and self-lazy stopped so (`clo-5390aeff759afa3d`), self-0 was right;
;; cohost.core/tree-seq and flatten are self-lazy's shape.

(defn self-0 [v] (let [w (fn w [n] (if (vector? n) (mapv w n) (inc n)))] (w v)))
(defn self-1 [v a] (let [w (fn w [n] (if (vector? n) (mapv w n) (+ a n)))] (w v)))
(defn self-2 [v a b] (let [w (fn w [n] (if (vector? n) (mapv w n) (+ a b n)))] (w v)))
(defn self-3 [v a b c] (let [w (fn w [n] (if (vector? n) (mapv w n) (+ a b c n)))] (w v)))
(defn self-4 [v a b c d] (let [w (fn w [n] (if (vector? n) (mapv w n) (+ a b c d n)))] (w v)))
(defn self-5 [v a b c d e] (let [w (fn w [n] (if (vector? n) (mapv w n) (+ a b c d e n)))] (w v)))
(defn self-lazy [branch? children root]
  (let [w (fn w [n] (lazy-seq (cons n (when (branch? n) (mapcat w (children n))))))] (w root)))

(defmacro at-0 [] (self-0 [1 [2]]))
(defmacro at-1 [] (self-1 [1 [2]] 1))
(defmacro at-2 [] (self-2 [1 [2]] 1 10))
(defmacro at-3 [] (self-3 [1 [2]] 1 10 100))
(defmacro at-4 [] (self-4 [1 [2]] 1 10 100 1000))
(defmacro at-5 [] (self-5 [1 [2]] 1 10 100 1000 10000))
(defmacro at-lazy [] (vec (self-lazy vector? seq [1 [2 3]])))
(defmacro at-tree-seq [] (vec (tree-seq vector? seq [1 [2 3]])))
(defmacro at-flatten [] (vec (flatten [1 [2 [3]]])))

(deftest a-self-naming-fn-with-captures-at-expansion
  (is (= [2 [3]] (at-0)))
  (is (= [2 [3]] (at-1)))
  (is (= [12 [13]] (at-2)))
  (is (= [112 [113]] (at-3)))
  (is (= [1112 [1113]] (at-4)))
  (is (= [11112 [11113]] (at-5))))

(deftest a-self-naming-lazy-walk-at-expansion
  (is (= [[1 [2 3]] 1 [2 3] 2 3] (at-lazy)))
  (is (= [[1 [2 3]] 1 [2 3] 2 3] (at-tree-seq)))
  (is (= [1 2 3] (at-flatten))))

(deftest the-same-at-run-time
  (is (= [2 [3]] (self-1 [1 [2]] 1)))
  (is (= [1112 [1113]] (self-4 [1 [2]] 1 10 100 1000)))
  (is (= [[1 [2 3]] 1 [2 3] 2 3] (vec (self-lazy vector? seq [1 [2 3]])))))
