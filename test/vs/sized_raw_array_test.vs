;; sized_raw_array_test.vs — THE ZEROED RAW ARRAY (program_runtime.vs rt-arr-zeros, core.vs prog-h-arr-sized, 2026-12-19):
;; `(long-array n)` and its siblings of a size make the raw array in one pass, every element written 0. These are the
;; array's answers — its length, its zeros (over memory an earlier array wrote and let go, too), its writes and reads,
;; each array its own — at sizes in every allocation path (a small class, past 10,240 B, past one region). Every
;; expected value is JVM Clojure 1.12's.
(ns sized-raw-array-test
  (:require [clojure.test :refer [deftest is]]))

(defn sum-longs [a] (loop [i 0 s 0] (if (< i (alength a)) (recur (inc i) (+ s (aget a i))) s)))
(defn sum-dbls [a] (loop [i 0 s 0.0] (if (< i (alength a)) (recur (inc i) (+ s (aget a i))) s)))
;; k arrays of n, each read whole (0 expected) and then filled with 99s before it is let go: the next one is made over
;; whatever the allocator hands back
(defn churn-longs [k n]
  (loop [r 0 s 0]
    (if (< r k)
      (let [a (long-array n)
            z (sum-longs a)]
        (loop [i 0] (if (< i n) (do (aset a i 99) (recur (inc i))) nil))
        (recur (inc r) (+ s z)))
      s)))
(defn churn-dbls [k n]
  (loop [r 0 s 0.0]
    (if (< r k)
      (let [a (double-array n)
            z (sum-dbls a)]
        (loop [i 0] (if (< i n) (do (aset a i 7.5) (recur (inc i))) nil))
        (recur (inc r) (+ s z)))
      s)))

(deftest every-element-is-zero
  (is (= [0 0 0] (vec (long-array 3))))
  (is (= [] (vec (long-array 0))))
  (is (= 0 (alength (long-array 0))))
  (is (= [0 0] (vec (int-array 2))))
  (is (= [0 0] (vec (short-array 2))))
  (is (= [0.0 0.0] (vec (double-array 2))))
  (is (= [0.0] (vec (float-array 1))))
  (is (= 1 (alength (long-array 1))))
  (is (= 0 (sum-longs (long-array 1000))))
  (is (= 0.0 (sum-dbls (double-array 1000)))))

(deftest every-allocation-path
  (is (= 2000 (alength (long-array 2000))) "past the largest bitmap class")
  (is (= 0 (sum-longs (long-array 2000))))
  (is (= 200000 (alength (long-array 200000))) "past one region")
  (is (= 0 (sum-longs (long-array 200000))))
  (is (= 0 (aget (long-array 200000) 199999)))
  (is (= 0.0 (sum-dbls (double-array 150000)))))

(deftest zeros-over-memory-an-earlier-array-wrote
  (is (= 0 (churn-longs 3000 16)))
  (is (= 0 (churn-longs 300 700)))
  (is (= 0 (churn-longs 20 5000)))
  (is (= 0.0 (churn-dbls 3000 16)))
  (is (= 0.0 (churn-dbls 300 700))))

(deftest writes-and-reads
  (let [a (long-array 5)]
    (aset a 2 7)
    (aset a 4 -9223372036854775808)
    (is (= [0 0 7 0 -9223372036854775808] (vec a)))
    (is (= 7 (aget a 2)))
    (is (= 5 (alength a)))
    (is (= 5 (count a))))
  (let [a (double-array 3)]
    (aset a 0 1.5)
    (is (= [1.5 0.0 0.0] (vec a))))
  (let [a (int-array 4)]
    (aset a 3 (int 9))
    (is (= [0 0 0 9] (vec a))))
  (let [a (long-array 4) b (long-array 4)]
    (aset a 0 1)
    (is (= 0 (aget b 0)) "each array its own elements")
    (is (= 1 (aget a 0)))))

(deftest sizes-refused
  (is (thrown? NegativeArraySizeException (long-array -1)))
  (is (thrown? NegativeArraySizeException (double-array -5)))
  (is (thrown? ArrayIndexOutOfBoundsException (aget (long-array 3) 3)))
  (is (thrown? ArrayIndexOutOfBoundsException (aset (long-array 3) 3 1))))
