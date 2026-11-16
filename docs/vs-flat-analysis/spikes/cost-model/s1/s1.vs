(ns cm.s1 (:require [vs.memstat :as m]))
(defn now [] (System/nanoTime))
(defn report [what n dt lap r]
  (let [ab (m/lap-bytes lap) a (nth ab 0) fr (nth ab 1)]
    (println (str "CM " what " | n=" n " | ns/op*10=" (quot (* 10 dt) n) " | alloc B/op*10=" (quot (* 10 a) n) " | kept B/op*10=" (quot (* 10 (- a fr)) n) " | result " r))))
(defn bench [what f v n]
  (f v 1000)
  (m/lap!)
  (let [t0 (now) r (f v n) t1 (now) lap (m/lap!)]
    (report what n (- t1 t0) lap r)))

(defn loop-only [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s 1.5)) s)))
(defn loop-int [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s 3)) s)))
(defn byte-scan [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (bit-and i 1023)))) a)))
(defn u16-at [s i] (+ (.charCodeAt s i) (* 256 (.charCodeAt s (+ i 1)))))
(defn offset-slot-read [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16-at s (* 2 (bit-and i 1023)))))) a)))
(defn offset-slot-inline [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (let [j (* 2 (bit-and i 1023))] (+ (.charCodeAt s j) (* 256 (.charCodeAt s (+ j 1)))))))) a)))

(let [n 200000
      s (apply str (repeat 8000 "abcdefgh"))]
  (bench "bare loop + float add" loop-only nil n)
  (bench "bare loop + int add" loop-int nil n)
  (bench "inline (.charCodeAt s i)" byte-scan s n)
  (bench "u16-at helper then byte" offset-slot-read s n)
  (bench "u16 inline then byte" offset-slot-inline s n)
  (bench "bare loop + float add (again)" loop-only nil n))
