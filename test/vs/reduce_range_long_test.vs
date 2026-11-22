(ns reduce-range-long-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A range's reduce (vs.core prog-h-reduce-range, kind 1; prog-h-reduce-count, kind 2: `(range)`) hands each element to
;; the reducing fn as a Long — Clojure's LongRange. MEASURED before (pair 3535c2e5, both forms' records minted by
;; a5e9a058, whose uni frame typed the counter an f64 and boxed it as a FLOAT box): every element read as a Double key,
;; and a vector reads no Double key (-c2-get3, CP10), so (get v i) answered nil — and eve's xxh3 (eve.hamt-util mul128,
;; `(update c (+ i j) + …)` over (range 4)) threw inside every eve/deftype expansion, the eve mint's 17 E rows.

(def v [10 20 30])

(deftest a-range-reduces-longs
  (testing "a bounded range (kind 1): seeded, unseeded, stepped, offset"
    (is (= [10 20 30] (reduce (fn [c i] (conj c (get v i))) [] (range 3))))
    (is (= [10 30] (reduce (fn [c i] (conj c (get v i))) [] (range 0 3 2))))
    (is (= [20 30] (reduce (fn [c i] (conj c (get v i))) [] (range 1 3))))
    (is (= [true true] (reduce (fn [c i] (conj c (contains? v i))) [] (range 2))))
    (is (= 6 (reduce + (range 4))))
    (is (= 20 (reduce (fn [a i] (if (= i 1) (reduced (get v i)) a)) nil (range 3)))))
  (testing "an unbounded range (kind 2)"
    (is (= [10 20] (reduce (fn [c i] (if (= 2 (count c)) (reduced c) (conj c (get v i)))) [] (range))))))

(deftest what-reduces-a-range
  (testing "the callers that reach the range's reduce"
    (is (= [10 20] (into [] (map (fn [i] (get v i))) (range 2))))
    (is (= [10 20] (let [a (atom [])] (run! (fn [i] (swap! a conj (get v i))) (range 2)) @a)))
    ;; eve.hamt-util mul128's limb product, its shape exactly
    (is (= [3 10 8 0]
           (let [av [1 2] bv [3 4]]
             (reduce (fn [c i] (reduce (fn [c j] (update c (+ i j) + (* (av i) (bv j)))) c (range 2)))
                     [0 0 0 0] (range 2)))))))
