(ns cm.marg (:require [vs.memstat :as m]))
(defn now [] (System/nanoTime))
(defn cls-str [lap]
  (loop [c 0 acc ""]
    (if (< c 15)
      (recur (inc c) (if (pos? (nth lap c)) (str acc " c" c ":" (nth lap c) "/" (nth lap (+ 16 c))) acc))
      (if (pos? (nth lap 32)) (str acc " c15:+" (nth lap 32) "B") acc))))
(defn report [what n dt lap r]
  (let [ab (m/lap-bytes lap) a (nth ab 0) fr (nth ab 1)]
    (println (str "CM|" what "|" n "|" (quot (* 10 dt) n) "|" (quot (* 10 a) n) "|" (quot (* 10 (- a fr)) n) "|" r "|" (cls-str lap)))))
(defn bench [what f v n]
  (f v 2000)
  (m/lap!)
  (let [t0 (now) r (f v n) t1 (now) lap (m/lap!)]
    (report what n (- t1 t0) lap r)))
;; marginal cost of a fresh box, and the cliff at 4,096. Callees are defined after their callers (real calls); every
;; argument is a let-bound raw local, boxed once where it is passed.
(declare k1 k2 k3 k4)
(defn M-0 [v n] (loop [i 0 s 0] (if (< i n) (let [a (bit-and i 1023)] (recur (inc i) (if (nil? (k1 a)) s (inc s)))) s)))
(defn M-1 [v n] (loop [i 0 s 0] (if (< i n) (let [a (+ i 100000)] (recur (inc i) (if (nil? (k1 a)) s (inc s)))) s)))
(defn M-2 [v n] (loop [i 0 s 0] (if (< i n) (let [a (+ i 100000) b (+ i 200000)] (recur (inc i) (if (nil? (k2 a b)) s (inc s)))) s)))
(defn M-3 [v n] (loop [i 0 s 0] (if (< i n) (let [a (+ i 100000) b (+ i 200000) c (+ i 300000)] (recur (inc i) (if (nil? (k3 a b c)) s (inc s)))) s)))
(defn M-4 [v n] (loop [i 0 s 0] (if (< i n) (let [a (+ i 100000) b (+ i 200000) c (+ i 300000) d (+ i 400000)] (recur (inc i) (if (nil? (k4 a b c d)) s (inc s)))) s)))
(defn M-0x2 [v n] (loop [i 0 s 0] (if (< i n) (let [a (bit-and i 1023) b (bit-and i 511)] (recur (inc i) (if (nil? (k2 a b)) s (inc s)))) s)))
;; the cliff: the loop counter itself as the argument, 4,000 at a time (every box from the table) and all at once
(defn cnt [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (k1 i)) s (inc s))) s)))
(defn M-under [v n] (loop [k 0 t 0] (if (< k 50) (recur (inc k) (+ t (cnt v 4000))) t)))
(defn M-over  [v n] (cnt v n))
;; a hot value past 4,096: the SAME number boxed every iteration (the memo is not consulted inside a scope)
(defn M-hot [v n] (loop [i 0 s 0] (if (< i n) (let [a (+ (bit-and i 0) 100000)] (recur (inc i) (if (nil? (k1 a)) s (inc s)))) s)))
;; a double: one box where the rung boxes it once (a let-bound Double local)
(defn M-d1 [v n] (loop [i 0 s 0] (if (< i n) (let [a (* 1.5 i)] (recur (inc i) (if (nil? (k1 a)) s (inc s)))) s)))
(defn k1 [x] x)
(defn k2 [x y] x)
(defn k3 [x y z] x)
(defn k4 [x y z w] x)

(let [n 200000]
  (bench "real call, 1 small int local arg: no fresh box" M-0 nil n)
  (bench "real call, 2 small int local args: no fresh box" M-0x2 nil n)
  (bench "real call, 1 int local arg past 4,096: 1 fresh box" M-1 nil n)
  (bench "real call, 2 int local args past 4,096: 2 fresh boxes" M-2 nil n)
  (bench "real call, 3 int local args past 4,096: 3 fresh boxes" M-3 nil n)
  (bench "real call, 4 int local args past 4,096: 4 fresh boxes" M-4 nil n)
  (bench "the loop counter as the argument, 50 x 4,000 (never past 4,095)" M-under nil n)
  (bench "the loop counter as the argument, 200,000 at once" M-over nil n)
  (bench "the same number 100,000 boxed every iteration" M-hot nil n)
  (bench "real call, 1 double local arg" M-d1 nil n))
