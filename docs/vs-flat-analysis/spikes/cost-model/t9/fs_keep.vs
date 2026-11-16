(ns cm.fs-keep (:require [vs.memstat :as m]))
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
(defn L [a n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (aget a j)) s (inc s)))) s)))
(let [v (let [a (double-array 1024)] (loop [i 0] (when (< i 1024) (aset a i (* 1.5 i)) (recur (inc i)))) a)]
  (bench "fs_keep" L v 400000))
