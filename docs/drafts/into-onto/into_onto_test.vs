(ns into-onto-test
  (:require [clojure.test :refer [deftest is]]))
;; (into TO XF FROM) onto a vector that holds items, against conj of each output in turn
(defn by-conj [to xf from] (reduce (fn [a x] (conj a x)) to (sequence xf from)))
(def xfs [(map inc) (filter odd?) (comp (map inc) (filter odd?)) (keep (fn [x] (if (even? x) nil (str x)))) (take 5) (comp (take 3) (map str))
          (drop 2) (mapcat (fn [x] [x x])) (partition-all 3) (dedupe) (distinct) (interpose :i) (take-while (fn [x] (< x 40))) (map-indexed vector)])
(deftest each-stage
  (doseq [to [[1] [1 2 3] (vec (range 40)) (vec (range 1500)) (with-meta [7] {:a 1})] n [0 1 3 33 200] k (range (count xfs))]
    (let [r (into to (nth xfs k) (range n)) w (by-conj to (nth xfs k) (vec (range n)))]
      (is (= w r)) (is (vector? r)) (is (= (meta to) (meta r))))))
(deftest completions
  (is (= 3 (into [9] (halt-when odd?) [2 4 3 6])))
  (is (= 3 (into [9] (comp (map identity) (halt-when odd?)) [2 4 3 6])))
  (is (= [[9 2 4] 3] (into [9] (halt-when odd? (fn [r x] [r x])) [2 4 3 6])))
  (is (= [9 2 4] (into [9] (halt-when odd?) [2 4]))))
(deftest a-program-transducer
  (let [seen (fn [rf] (fn ([] (rf)) ([r] (rf r)) ([r x] (rf (rf r x) x))))]
    (is (= [9 1 1 2 2] (into [9] seen [1 2])))
    (is (= [9 2 2 3 3] (into [9] (comp (map inc) seen) [1 2])))))
(deftest a-transducer-that-reads-its-accumulator
  (let [cnt (fn [rf] (fn ([] (rf)) ([r] (rf r)) ([r x] (rf r (count r)))))]
    (is (= [9 9 2 3] (into [9 9] cnt [0 0])))
    (is (= [9 9 2 3] (into [9 9] (comp (map inc) cnt) [0 0])))))
(deftest the-target-stays
  (let [to (vec (range 50))] (into to (map inc) (range 1000)) (is (= (range 50) to)))
  (is (= [1 2 3 4] (loop [i 0 a [1]] (if (< i 3) (recur (inc i) (into a (map (fn [x] (+ x i))) [2])) a))))
  (is (= [1 [:a 2]] (into [1] (map identity) {:a 2})))
  (is (= [1] (into [1] (map inc) nil))))
(deftest what-throws
  (is (= "boom" (try (into [1] (map (fn [x] (if (= x 5) (throw (ex-info "boom" {})) x))) (range 10)) (catch Throwable e (.getMessage e)))))
  (is (= '(3 2 1 0) (into '(0) (map inc) [0 1 2]))) (is (= #{0 1 2} (into #{0} (map inc) [0 1])))  (is (= {:a 1 :b 2} (into {:a 1} (map identity) [[:b 2]]))))
