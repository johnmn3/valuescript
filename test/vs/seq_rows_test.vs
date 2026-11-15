(ns seq-rows-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Regression rows for collection fns: `conj` of a long string onto a list, `first` of a list whose head is larger
;; than a small block, `set` of a list, `take-nth`, two-collection `mapcat`, and `apply` with a leading arg over three
;; or more items. Each of these once trapped or returned a wrong answer.

(defn- str-of [n] (loop [s "" i 0] (if (< i n) (recur (str s "a") (inc i)) s)))

(deftest conj-long-string-onto-list
  (is (= 8193 (count (first (conj (list 1) (str-of 8193))))))
  (is (= 9000 (count (first (conj '(1) (str-of 9000))))))
  (is (= 9000 (count (first (cons (str-of 9000) '(1)))))))

;; `first` of a list reads its head in place: the values made between the reads (each a 232-character string, the
;; size of the reader's 288-byte blocks) stay whole
(defn- digits [i] (apply str (repeat 232 (str (mod i 10)))))
(defn- made-around-firsts [lst]
  (loop [i 0 acc []]
    (if (< i 40)
      (let [s (digits i)] (first lst) (recur (inc i) (conj acc s)))
      acc)))
(defn- whole? [v] (every? (fn [s] (and (string? s) (= 232 (count s)))) v))

(deftest first-of-a-list-reads-its-head-in-place
  (let [head (apply str (repeat 2000 "x"))
        lst (list head 1 2)]
    (is (whole? (made-around-firsts lst)) "a 2,000-character head")
    (is (= head (first lst))))
  (let [m (into {} (map (fn [i] [i (digits i)]) (range 8)))
        lst (list m 1)]
    (is (whole? (made-around-firsts lst)) "a map of eight strings at the head")
    (is (= m (first lst)))))

(deftest set-of-seqs
  (let [s (set (cons 1 [2 3]))]
    (is (= 3 (count s)))
    (is (contains? s 1)))
  (is (= 3 (count (set (list 1 2 3)))))
  (is (= #{1 2} (set (map inc [0 1 1]))))
  (is (= 3 (count (set [1 2 3])))))

(deftest take-nth-and-mapcat
  (is (= [1 3 5] (vec (take-nth 2 [1 2 3 4 5]))))
  (is (= [0 3] (vec (take-nth 3 (range 6)))))
  (is (= [1 3 2 4] (vec (mapcat vector [1 2] [3 4]))))
  ;; a step below 1 repeats the first item without end — Clojure's take-nth, (drop 0 s) is s (UP1 B3; it threw)
  (is (= [1 1 1] (vec (take 3 (take-nth 0 [1 2]))))))

(defn- sum4 [a b c d] (+ a b c d))

(deftest apply-leading-args
  (is (= "a012" (apply str "a" (range 3))))
  (is (= "a012" (apply str "a" [0 1 2])))
  (is (= 10 (apply + 1 [2 3 4])))
  (is (= 10 (apply sum4 1 [2 3 4])))
  (is (= [1 2 3 4] (apply vector 1 [2 3 4]))))
