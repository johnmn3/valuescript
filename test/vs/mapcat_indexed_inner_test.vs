(ns mapcat-indexed-inner-test
  "C11: a fused mapcat whose fn answers a vector at run time walks it by index;
   any other answer (a list, a lazy seq, nil, a map, a string's chars) by the seq
   walk. Each answer is a constant derived by hand."
  (:require [clojure.test :refer [deftest testing is]]))

(defn g2 [x] [x (inc x)])
(defn gl [x] (list x (inc x)))
(defn gz [x] (map inc (range x)))
(defn gn [x] (when (odd? x) [x]))
(defn gs [x] (subvec [x (inc x) (+ x 2)] 1))
(defn ge [x] (first {x (* 10 x)}))
(defn gm [x] (if (even? x) [x x] (list x)))

(deftest indexed-inner-answers
  (testing "a named fn answering a vector"
    (is (= 1006000 (reduce + 0 (map #(+ % 3) (mapcat g2 (range 1000))))))
    (is (= 500000 (reduce + 0 (filter even? (mapcat g2 (range 1000))))))
    (is (= 1000000 (reduce + 0 (mapcat g2 (range 1000)))))
    (is (= 999 (reduce max 0 (mapcat g2 (range 999))))))
  (testing "the other answers walk as seqs"
    (is (= 100 (reduce + 0 (mapcat gl (range 10)))))
    (is (= (reduce + 0 (map (fn [x] (quot (* x (inc x)) 2)) (range 10))) (reduce + 0 (mapcat gz (range 10)))))
    (is (= 25 (reduce + 0 (mapcat gn (range 10)))))
    (is (= 65 (reduce + 0 (map (fn [y] (if (vector? y) 0 y)) (mapcat gm (range 10)))))))
  (testing "vector-like answers: a subvec, a map entry"
    (is (= (+ 45 10 45 20) (reduce + 0 (mapcat gs (range 10)))))
    (is (= (* 11 45) (reduce + 0 (mapcat ge (range 10))))))
  (testing "a mix per element, in order"
    (is (= [0 0 1 2 2 3] (reduce conj [] (mapcat gm (range 4))))))
  (testing "a vector parameter source and an anonymous non-literal fn"
    (is (= 13 (reduce + 0 (mapcat g2 [1 2 2]))))
    (is (= 90 (reduce + 0 (mapcat (fn [x] (vec (repeat 2 x))) (range 10))))))
  (testing "nested mapcat: the first walks as a seq, the last by index"
    (is (= (* 4 45) (reduce + 0 (mapcat (fn [y] (vector y y)) (mapcat (fn [x] (vector x x)) (range 10))))))))
