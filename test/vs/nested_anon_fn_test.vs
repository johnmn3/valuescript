(ns nested-anon-fn-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A #(…) inside a #(…) keeps its arg literals its own (reader.vs vs-anon-fn-form?, F3). MEASURED before at c67d1de2e9:
;; bench/plb2/auto_bench.vs Bench 2's `#(->> data … (map #(* % %)) …)` read the outer as (fn [%1] …) — the inner's `%` taken for
;; the outer's — and its call with no argument threw ArityException "Wrong number of args (0) passed to a fn". Clojure's reader
;; refuses a nested #(…); this reader scopes each. A written (fn [x] … % …) inside #(…) is no #(…): its % stays the enclosing one's.

(defn- call0 [f] (f))

(deftest an-inner-anon-fn-owns-its-args
  (is (= [1 4 9] (call0 #(vec (map #(* % %) [1 2 3])))))
  (is (= 11 (#(+ % (#(* 2 %) 5)) 1)))
  (is (= 8 (#(+ %1 (#(* %1 %2) %1 3)) 2)))
  (is (= [[1 2] 3] (#(vector (#(vector %1 %2) %1 %2) %3) 1 2 3)))
  (is (= 20 (reduce + (call0 #(->> (range 5) (map #(* % 2))))))))

(deftest a-written-fn-inside-an-anon-fn-sees-its-arg
  (is (= 11 ((#(fn [x] (+ x %)) 1) 10)))
  (is (= [2 3] (#(mapv (fn [x] (+ x %)) [1 2]) 1))))

(deftest the-reader-shape
  (is (= '(fn [%1 %2] (a (fn [%1] (let [% %1] (b %))) %2)) '#(a #(b %) %2)))
  (is (= '(fn [] (a (fn [& %&] (b %&)))) '#(a #(b %&)))))
