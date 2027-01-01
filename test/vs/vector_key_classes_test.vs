;; The key of a vector's assoc and assoc!, where it is no int: the class of what is thrown, and the keys Clojure takes.
;; Before (b1e98b21a83): a Double key trapped, past every try; 1N was refused; nil, :k and "0" raised
;; another class
(ns vector-key-classes-test
  (:require [clojure.test :refer [deftest is testing]]))
(defn thrown [f]
  (try (f)
    (catch IllegalArgumentException e [:arg (.getMessage e)])
    (catch IndexOutOfBoundsException _ :bounds)
    (catch ClassCastException _ :cast)
    (catch NullPointerException _ :null)
    (catch UnsupportedOperationException _ :unsupported)
    (catch Throwable _ :other)))
(def v [10 20 30])
(def no-integer [1.0 1.5 -0.5 1e300 ##NaN ##Inf 1/2 7/2 1.0M nil :k "0" 'q \a true [1] {} #{}])
(deftest a-key-that-is-no-integer
  (let [bad [:arg "Key must be integer"]]
    (doseq [k no-integer]
      (testing (pr-str k)
        (is (= bad (thrown #(assoc v k :x))))
        (is (= bad (thrown #(assoc! (transient v) k :x))))
        (is (= bad (thrown #(assoc v 0 1 k :x))))
        (is (= bad (thrown #(assoc! (transient v) 0 1 k :x))))
        (is (= bad (thrown #(update v k (fn [_] :x)))))
        (is (= bad (thrown #(assoc-in [v] [0 k] :x))))
        (is (= bad (thrown #(assoc (vec (range 100)) k :x))))
        (is (= bad (thrown #(assoc (subvec v 1) k :x))))
        (is (= bad (thrown #(assoc (first {1 2}) k :x))))
        (is (= bad (thrown #(assoc [] k :x))))))
    (testing "in an owned loop"
      (is (= bad (thrown #(loop [i 0 w v] (if (< i 9) (recur (inc i) (assoc w (if (= i 5) 0.5 0) i)) w))))))))
(deftest a-bigint-key
  (is (= [10 :x 30] (assoc v 1N :x)))
  (is (= [10 20 30 :x] (assoc v 3N :x)))
  (is (= [10 :x 30] (persistent! (assoc! (transient v) 1N :x))))
  (is (= [10 20 30 :x] (persistent! (assoc! (transient v) 3N :x))))
  (is (= [10 :x 30] (update v 1N (fn [_] :x))))
  (is (= [[10 :x 30]] (assoc-in [v] [0 1N] :x)))
  (doseq [k [4N -1N 99999999999999999999N 4 -1]]
    (is (= :bounds (thrown #(assoc v k :x))))
    (is (= :bounds (thrown #(assoc! (transient v) k :x)))))
  (testing "a long past an int is read by its low 32 bits (intValue)"
    (doseq [k [4294967297 4294967297N 18446744073709551617N]]
      (is (= [10 :x 30] (assoc v k :x)))
      (is (= [10 :x 30] (persistent! (assoc! (transient v) k :x)))))))
(deftest any-key-of-a-map
  (doseq [k no-integer]
    (is (= 1 (count (assoc nil k :x)) (count (assoc {} k :x)) (count (persistent! (assoc! (transient {}) k :x)))))))
(deftest the-integer-keys-as-before
  (doseq [n [0 1 5 31 32 33 1024 1057]]
    (let [w (vec (range n))]
      (is (= (conj w :x) (assoc w n :x) (persistent! (assoc! (transient w) n :x))))
      (is (= (mapv - w) (reduce (fn [a i] (assoc a i (- i))) w w)
             (persistent! (reduce (fn [a i] (assoc! a i (- i))) (transient w) w)))))))
(println "TEST-END vector-key-classes-test")
