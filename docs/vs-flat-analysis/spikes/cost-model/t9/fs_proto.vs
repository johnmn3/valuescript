(ns cm.fs-proto (:require [vs.memstat :as m]))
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
(defprotocol Shape (area [this]))
(deftype Sq [^:int32 side] Shape (area [_] side))
(defn L [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (area r)) s (inc s))) s)))
(let [v (Sq. 5)]
  (bench "fs_proto" L v 400000))
