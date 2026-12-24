;; elided_loop_hold_test.vs — THE ELIDED LOOP HOLDS NOTHING (jit_wasm.vs w5-loop-hold-flags, 2026-12-19): a loop whose
;; inits and body allocate nothing opens no scope, and in a frame with scopes its locals take no hold — every value
;; they can name was alive before the loop and is kept by the scope open around it. These rows send values of every
;; kind through such a loop's locals and read them after it. Every expected value is JVM Clojure 1.12's.
(ns elided-loop-hold-test
  (:require [clojure.test :refer [deftest is]]))

(defn alt-kw [n ka kb] (loop [i 0 k ka acc 0] (if (< i n) (if (= k :a) (recur (inc i) kb (inc acc)) (recur (inc i) ka acc)) acc)))
(defn swap-first [n a b] (loop [i 0 x a y b] (if (< i n) (recur (inc i) y x) x)))
(defn pick-last [n a b] (loop [i 0 k a] (if (< i n) (recur (inc i) (if (identical? k a) b a)) k)))
(defn swap-both [n a b] (loop [i 0 x a y b] (if (< i n) (recur (inc i) y x) [x y])))
(defn keep-or-nil [n a] (loop [i 0 x a] (if (< i n) (recur (inc i) (if (identical? x a) nil a)) x)))

(deftest a-keyword-through-the-loop
  (is (= 0 (alt-kw 0 :a :b)))
  (is (= 5 (alt-kw 10 :a :b)))
  (is (= 0 (alt-kw 10 :b :a)) "k goes back to ka, which is not :a")
  (is (= 10 (alt-kw 10 :a :a)))
  (is (= 0 (alt-kw 10 :b :c)))
  (is (= 500000 (alt-kw 1000000 (keyword (str "a")) (keyword (str "b"))))))

(deftest any-value-through-the-loop
  (is (= "s" (swap-first 0 "s" [1 2])))
  (is (= [1 2] (swap-first 1 "s" [1 2])))
  (is (= "s" (swap-first 1000 "s" [1 2])))
  (is (= {:k 1} (pick-last 3 [9] {:k 1})))
  (is (= [9] (pick-last 4 [9] {:k 1})))
  (is (= [[1 2] "s"] (swap-both 1 "s" [1 2])))
  (is (nil? (keep-or-nil 1 [1])))
  (is (= [1] (keep-or-nil 2 [1]))))

(deftest a-fresh-value-outlives-the-loop
  (let [v (vec (range 50)) w (str "w" (count v))]
    (is (= 50 (count (swap-first 4 v w))))
    (is (= "w50" (swap-first 5 v w)))
    (is (= (conj v 9) (conj (swap-first 2 v w) 9)))
    (is (= 49 (peek (swap-first 100000 v w))))))

(deftest fresh-values-each-time-around
  ;; the caller's loop makes two values an iteration and its scope frees them; the callee's loop only names them
  (is (= 4950 (loop [r 0 s 0]
                (if (< r 100)
                  (let [v (vec (range r)) w (str "w" r)] (recur (inc r) (+ s (count (swap-first 4 v w)))))
                  s))))
  (is (= 290 (loop [r 0 s 0]
               (if (< r 100)
                 (let [v (vec (range r)) w (str "w" r)] (recur (inc r) (+ s (count (swap-first 3 v w)))))
                 s)))))
