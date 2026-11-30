(ns mapcat-literal-inner-test
  "C11: a fused mapcat whose fn is a literal returning a vector literal walks the
   bound elements without building the vector. Each answer is checked against a
   constant derived by hand and against the same chain through an unfused route
   (the elements realized with vec first)."
  (:require [clojure.test :refer [deftest testing is]]))

(defn g2 [x] [x (inc x)])
(defn plain [c] (reduce + 0 (vec c)))

(deftest literal-inner-answers
  (testing "the scoreboard rows"
    (is (= 1006000 (reduce + 0 (map #(+ % 3) (mapcat (fn [x] [x (inc x)]) (range 1000))))))
    (is (= (plain (map #(+ % 3) (mapcat g2 (range 1000))))
           (reduce + 0 (map #(+ % 3) (mapcat (fn [x] [x (inc x)]) (range 1000))))))
    (is (= 500000 (reduce + 0 (filter even? (mapcat (fn [x] [x (inc x)]) (range 1000))))))
    (is (= (plain (filter even? (mapcat g2 (range 1000))))
           (reduce + 0 (filter even? (mapcat (fn [x] [x (inc x)]) (range 1000)))))))
  (testing "one to eight elements, and nine (the plain inner walk)"
    (is (= 45 (reduce + 0 (mapcat (fn [x] [x]) (range 10)))))
    (is (= (* 3 45) (reduce + 0 (mapcat (fn [x] [x x x]) (range 10)))))
    (is (= (+ (* 8 45) (* 28 10)) (reduce + 0 (mapcat (fn [x] [x (+ x 1) (+ x 2) (+ x 3) (+ x 4) (+ x 5) (+ x 6) (+ x 7)]) (range 10)))))
    (is (= (+ (* 8 45) (* 28 10) (* 9 45) (* 36 10))
           (+ (reduce + 0 (mapcat (fn [x] [x (+ x 1) (+ x 2) (+ x 3) (+ x 4) (+ x 5) (+ x 6) (+ x 7)]) (range 10)))
              (reduce + 0 (mapcat (fn [x] [x (+ x 1) (+ x 2) (+ x 3) (+ x 4) (+ x 5) (+ x 6) (+ x 7) (+ x 8)]) (range 10)))))))
  (testing "the order elements meet the next steps"
    (is (= [0 100 1 101 2 102] (reduce conj [] (mapcat (fn [x] [x (+ 100 x)]) (range 3))))))
  (testing "elements evaluated once each, in order, before the walk"
    (let [log (atom [])]
      (is (= 6 (reduce + 0 (mapcat (fn [x] [(do (swap! log conj [:a x]) x) (do (swap! log conj [:b x]) x)]) (range 3)))))
      (is (= [[:a 0] [:b 0] [:a 1] [:b 1] [:a 2] [:b 2]] @log))))
  (testing "a closure over a local, a param, a shadowing name, a destructured param"
    (let [k 10 x 1000]
      (is (= (+ 45 45 (* 10 10)) (reduce + 0 (mapcat (fn [x] [x (+ x k)]) (range 10)))))
      (is (= (* 10 1000) (reduce + 0 (map (fn [_] x) (mapcat (fn [x] [x]) (range 10)))))))
    (is (= 90 (reduce + 0 (mapcat (fn [[a b]] [a b]) (map (fn [i] [i i]) (range 10)))))))
  (testing "non-number elements, nil and a vector source"
    (is (= 3 (reduce + 0 (map count (mapcat (fn [x] [(str x) "ab"]) [1])))))
    (is (= 6 (reduce + 0 (map (fn [y] (if (nil? y) 1 y)) (mapcat (fn [x] [nil x]) [0 1 2])))))
    (is (= 12 (reduce + 0 (mapcat (fn [x] [x x]) [1 2 3])))))
  (testing "nested mapcat, and max as F"
    (is (= (* 4 45) (reduce + 0 (mapcat (fn [y] [y y]) (mapcat (fn [x] [x x]) (range 10))))))
    (is (= 9 (reduce max 0 (mapcat (fn [x] [x (- x)]) (range 10))))))
  (testing "the refused shapes still answer"
    (is (= 1 (->> (range 5) (mapcat (fn [x] [x x])) (take 3) (reduce + 0))))
    (is (= 6 (->> [[1 2] [] [3]] (mapcat identity) (reduce + 0))))))
