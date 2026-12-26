(ns split-rest-arm-test
  "A function with several argument lists of which one has & more is split into one body per list; the body with the rest
   list is named by a private leaf (its first byte 0x01). Every count of arguments reaches its own body: called by name,
   as a value, through apply; a macro with & body the same. 2026-12-26: a compiler whose jit_wasm.vs read that name with
   `subs` threw in each frame of the rest body, and the body was left out of the compile without a message."
  (:require [clojure.test :refer [deftest is testing]]))

(defn least* ([a] a) ([a b] (if (neg? (compare a b)) a b)) ([a b & more] (reduce least* (least* a b) more)))
(defn shape ([] [0]) ([a] [1 a]) ([a b] [2 a b]) ([a b & more] [:rest a b more]))
(defn rest0 ([a] [:one a]) ([a & more] [:more a more]))
(defn only-rest [& more] [(count more) more])
(defn after-two [a b & more] (list a b more))
(defn lang-name ([a] a) ([a & {:keys [x y]}] [a x y]))
(defn wide
  ([a b c d e f g h i j] [:ten a j])
  ([a b c d e f g h i j & more] [:more a j more])
  ([a] [:one a]))
(defmacro body-of [p & body] (list 'quote (list p (count body) body)))
(defmacro run-body ([] nil) ([x] x) ([x & body] (cons 'do (cons x body))))
(defmacro def-all [v & names] (cons 'do (map (fn [n] (list 'def n v)) names)))
(def-all 7 da db dc)
(defn- as-value [f args] (case (count args) 0 (f) 1 (f (nth args 0)) 2 (f (nth args 0) (nth args 1))
                           3 (f (nth args 0) (nth args 1) (nth args 2)) 4 (f (nth args 0) (nth args 1) (nth args 2) (nth args 3))))

(deftest every-count-by-name
  (is (= [1 1 1 1 1] [(least* 1) (least* 2 1) (least* 3 1 2) (least* 3 2 1 4) (least* 5 4 3 2 1)]))
  (is (= ["a" "a" "a"] [(least* "a") (least* "b" "a") (least* "c" "b" "a")]))
  (is (= [[0] [1 1] [2 1 2] [:rest 1 2 '(3)] [:rest 1 2 '(3 4)] [:rest 1 2 '(3 4 5)]]
         [(shape) (shape 1) (shape 1 2) (shape 1 2 3) (shape 1 2 3 4) (shape 1 2 3 4 5)]))
  (is (= [[:one 1] [:more 1 '(2)] [:more :k '(nil)] [:more 5000000000 '(2.5 1/2)]]
         [(rest0 1) (rest0 1 2) (rest0 :k nil) (rest0 5000000000 2.5 1/2)]))
  (is (= [[0 nil] [1 '(1)] [2 '(1 2)] [9 '(1 2 3 4 5 6 7 8 9)]]
         [(only-rest) (only-rest 1) (only-rest 1 2) (only-rest 1 2 3 4 5 6 7 8 9)]))
  (is (= ['(1 2 nil) '(1 2 (3)) '(1 2 (3 4))] [(after-two 1 2) (after-two 1 2 3) (after-two 1 2 3 4)]))
  (is (= [1 [1 2 3] [1 nil 3]] [(lang-name 1) (lang-name 1 :x 2 :y 3) (lang-name 1 :y 3)]))
  (is (= [[:one 1] [:ten 1 10] [:more 1 10 '(11)] [:more 1 10 '(11 12 13)]]
         [(wide 1) (wide 1 2 3 4 5 6 7 8 9 10) (wide 1 2 3 4 5 6 7 8 9 10 11) (wide 1 2 3 4 5 6 7 8 9 10 11 12 13)])))

(deftest every-count-as-a-value-and-through-apply
  (is (= [[0] [1 1] [2 1 2] [:rest 1 2 '(3)] [:rest 1 2 '(3 4)]] (map (fn [n] (as-value shape (vec (range 1 (inc n))))) (range 5))))
  (is (= [[0] [1 1] [2 1 2] [:rest 1 2 '(3)] [:rest 1 2 '(3 4)]] (map (fn [n] (apply shape (range 1 (inc n)))) (range 5))))
  (is (= [1 1 1] [(apply least* [3 1 2]) (reduce least* [3 1 2]) (apply least* 3 2 [1])]))
  (is (= ['(1 2 nil) '(1 2 (3))] [(apply after-two [1 2]) (apply after-two 1 [2 3])])))

(deftest a-macro-with-a-body
  (is (= ['(p 0 nil) '(p 1 (1)) '(p 3 (1 (a) "s"))] [(body-of p) (body-of p 1) (body-of p 1 (a) "s")]))
  (is (= [nil 1 2 4] [(run-body) (run-body 1) (run-body 1 2) (run-body 1 2 3 4)]))
  (is (= [7 7 7] [da db dc])))
