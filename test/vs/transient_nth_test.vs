(ns transient-nth-test
  (:require [clojure.test :refer [deftest is testing]]))
;; nth of a transient vector: Clojure's answers at every kind of index, and what it refuses. Values are held in the
;; vector as they were put there: a Double stays a Double, a BigInt a BigInt.
(defn thrown [f] (try (f) :none (catch IndexOutOfBoundsException _ :bounds) (catch ClassCastException _ :cast)
                   (catch UnsupportedOperationException _ :unsupported) (catch IllegalAccessError _ :spent)))
(deftest every-index
  (doseq [n [0 1 31 32 33 1000 1056 1057]]
    (let [v (vec (range n)) t (transient v)]
      (is (= (reduce + 0 v) (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (nth t i))) s))) (str n " elements"))
      (is (= v (mapv (fn [i] (nth t i)) (range n))))
      (is (= :bounds (thrown #(nth t n))))
      (is (= :bounds (thrown #(nth t -1))))
      (is (= :d (nth t n :d)))
      (is (= :d (nth t -1 :d))))))
(deftest the-values-kept
  (let [xs [1 1.0 1N nil false "a" \a :k 100000 -9007199254740993 9223372036854775807 [1 2] {:a 1}]
        t (transient xs)]
    (dotimes [i (count xs)]
      (is (= (nth xs i) (nth t i)))
      (is (= (class (nth xs i)) (class (nth t i))))
      (is (= (nth xs i) (nth t i :d))))))
(deftest reads-between-stores
  (loop [i 0 t (transient (vec (range 40))) m (vec (range 40))]
    (if (< i 400)
      (let [j (rem (* i 7) (count m)) x (+ 100000 i)
            a (nth t j)
            t (assoc! t j x) m2 (assoc m j x)
            t (if (zero? (rem i 5)) (conj! t i) t) m2 (if (zero? (rem i 5)) (conj m2 i) m2)
            t (if (zero? (rem i 11)) (pop! t) t) m2 (if (zero? (rem i 11)) (pop m2) m2)]
        (is (= (nth m j) a))
        (is (= (nth m2 (dec (count m2))) (nth t (dec (count m2)))))
        (is (= :bounds (thrown #(nth t (count m2)))))
        (recur (inc i) t m2))
      (is (= m (persistent! t))))))
(deftest a-value-read-outlives-its-slot
  (let [t (transient (vec (map (fn [i] (str "s" i)) (range 40))))
        a (nth t 3) b (nth t 39)
        t (assoc! t 3 "new") t (assoc! t 39 "new")]
    (is (= ["s3" "s39" "new" "new"] [a b (nth t 3) (nth t 39)]))))
(deftest a-transient-map-or-set-has-no-nth
  (is (= :unsupported (thrown #(nth (transient {:a 1}) 0))))
  (is (= :unsupported (thrown #(nth (transient #{1}) 0)))))
