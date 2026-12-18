;; zh_read_exit_test.vs — THE EXIT THAT ONLY READS (analyzer.vs zh-exit, 2026-12-18): an owned loop accumulator whose
;; exit only reads it — (count acc), (get acc k), (nth acc i) — is read as the transient it is; no persistent value is
;; made of a collection nothing can name after the exit. Every answer is the loop's as written, and every expected value
;; is JVM Clojure 1.12's. An exit that hands the accumulator out is still made persistent.
(ns zh-read-exit-test
  (:require [clojure.test :refer [deftest is]]))

(defn count-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn nth-conj [n k] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (* i i))) (nth v k))))
(defn get-assoc [n k] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i (str "v" i))) (get m k))))
(defn count-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 7) i)) (count m))))
(defn sum-exit [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (+ (count v) (nth v 0) (get v (dec n))))))
(defn get-default [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i i)) (get m :none (count m)))))
(defn two-exits [n flag] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (if flag (count v) v))))
(defn kept-elem [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v [i (str i)])) (nth v (quot n 2)))))

(deftest an-exit-that-counts
  (is (= 0 (count-conj 0)))
  (is (= 1000 (count-conj 1000)))
  (is (= 100000 (count-conj 100000)))
  (is (= 0 (count-assoc 0)))
  (is (= 7 (count-assoc 100))))

(deftest an-exit-that-reads-an-item
  (is (= 49 (nth-conj 10 7)))
  (is (= "v3" (get-assoc 10 3)))
  (is (nil? (get-assoc 10 99)))
  (is (= 19 (sum-exit 10)))
  (is (= 5 (get-default 5)))
  (is (= [50 "50"] (kept-elem 100)) "the item outlives the accumulator it was read from"))

(deftest an-exit-that-hands-the-accumulator-out
  (is (= 4 (two-exits 4 true)))
  (is (= [0 1 2 3] (two-exits 4 false)))
  (is (vector? (two-exits 4 false)))
  (is (= [0 1 2 3 9] (conj (two-exits 4 false) 9))))

(deftest run-again-and-again
  (is (= 30000 (loop [r 0 s 0] (if (< r 30) (recur (inc r) (+ s (count-conj 1000))) s))))
  (is (= 210 (loop [r 0 s 0] (if (< r 30) (recur (inc r) (+ s (count-assoc 1000))) s)))))
