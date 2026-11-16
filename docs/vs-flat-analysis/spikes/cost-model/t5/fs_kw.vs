(ns cm.fs-kw (:require [vs.memstat :as m]))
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
(defn L [m n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (:score m))) s)))
(let [v {:id 7 :name "station" :score 2.5 :active true}]
  (bench "fs_kw" L v 400000))
