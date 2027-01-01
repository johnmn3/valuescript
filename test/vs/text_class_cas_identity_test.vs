(ns text-class-cas-identity-test
  "Two reads the kernel makes on nearly every string and every atom write, by what a program sees of them. Is this value
   text: a symbol is a leaf that begins with byte 0x01, and so may a string. Is the atom's value still the one the writer
   read: identity, never equality. The bar for docs/drafts/kernel-reads."
  (:require [clojure.test :refer [deftest is testing]]))

(def soh (str (char 1)))
(def texts ["" "a" "k17" soh (str soh "a") (str soh soh) (str "a" soh) "é" "€" "😀" (str soh "é") (apply str (repeat 300 "x"))
            (apply str soh (repeat 300 "y")) (apply str (repeat 20000 "ab"))])

(deftest a-string-is-text-whatever-its-first-byte
  (doseq [s texts]
    (is (string? s))
    (is (not (symbol? s)))
    (is (= s (str s)))
    (is (= (str s 7) (apply str [s 7])))
    (is (= (+ 1 (count s)) (count (str s 7))))
    (is (= (+ 20 (count s)) (count (str s Long/MIN_VALUE))))
    (is (= s (subs (str s 12) 0 (count s))))
    (is (= s (get {s s} s)))
    (is (= (pr-str s) (pr-str (str s))))
    (is (= (first s) (when (pos? (count s)) (nth s 0))))))

(deftest a-symbol-is-no-text
  (doseq [y ['a 'k17 'ns/a (symbol "é") (symbol "a b")]]
    (is (symbol? y))
    (is (not (string? y)))
    (is (= (str y "7") (str (str y) 7)))
    (is (= (str y 7) (apply str [y 7])))
    (is (not= y (str y))))
  (doseq [k [:a :ns/a \a 1 1.5 nil true [1] {:a 1}]]
    (is (not (string? k)))
    (is (= (str k 7) (apply str [k 7])))))

(deftest a-cas-compares-identity
  (let [a (vec (range 40)) b (vec (range 40)) x (atom a)]
    (is (= a b))
    (is (false? (compare-and-set! x b :no)))
    (is (identical? a @x))
    (is (true? (compare-and-set! x a b)))
    (is (false? (compare-and-set! x a :no)))
    (is (true? (compare-and-set! x b :yes)))
    (is (= :yes @x)))
  (testing "a thousand values made one after another, each neighbour's address close to the last"
    (let [vs (mapv (fn [i] {:i i}) (range 1000)) x (atom (first vs))]
      (doseq [i (range 999)]
        (is (false? (compare-and-set! x (nth vs (inc i)) nil)))
        (is (true? (compare-and-set! x (nth vs i) (nth vs (inc i))))))
      (is (identical? (peek vs) @x)))))

(deftest no-write-is-lost
  (let [x (atom [0 {}])
        fs (mapv (fn [k] (future (dotimes [i 500] (swap! x (fn [[n m]] [(inc n) (assoc m k i)]))))) (range 4))]
    (run! deref fs)
    (is (= [2000 {0 499 1 499 2 499 3 499}] @x)))
  (let [x (atom 0) won (atom 0)
        fs (mapv (fn [_] (future (dotimes [_ 500] (loop [] (let [v @x] (if (compare-and-set! x v (inc v)) (swap! won inc) (recur))))))) (range 4))]
    (run! deref fs)
    (is (= 2000 @x @won))))
