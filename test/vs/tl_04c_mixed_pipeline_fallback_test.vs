(ns tl-04c-mixed-pipeline-fallback-test
  "tl-04c mixed-pipeline-fallback — pipelines mixing transducible steps with
   a non-transducible step (a side-effecting map fn, an `apply` reduction)
   fall back safely: the non-transducible step is not dropped, reordered or
   fused, and results match unfused semantics exactly, side effects included."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest tl-04c-mixed-pipeline-fallback
  (testing "side-effecting fn inside a fused map keeps exact order and count"
    (let [log1 (atom []) log2 (atom [])]
      (is (= (->> (range 10)
                  (map (fn [x] (do (swap! log1 conj x) (inc x))))
                  (filter odd?)
                  vec)
             (vec (x>> (range 10)
                       (map (fn [x] (do (swap! log2 conj x) (inc x))))
                       (filter odd?)))))
      (is (= @log1 @log2) "side effects fire in the same order")))
  (testing "a non-transducible step (apply) terminates fusion, results match"
    (is (= (->> (range 10) (map inc) (filter odd?) (apply +))
           (x>> (range 10) (map inc) (filter odd?) (apply +)))))
  (testing "mixed transducible/non-transducible/transducible sandwich"
    (let [seen1 (atom []) seen2 (atom [])
          se1 (fn [x] (do (swap! seen1 conj x) (* x 2)))
          se2 (fn [x] (do (swap! seen2 conj x) (* x 2)))]
      (is (= (->> (range 20) (map inc) (map se1) (filter odd?) (take 5) vec)
             (vec (x>> (range 20) (map inc) (map se2) (filter odd?) (take 5)))))
      (is (= @seen1 @seen2) "the side-effecting step fires identically"))))
