(ns cm.everead-f64 (:require [vs.memstat :as m]))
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
;; Eve's rf64, the JVM branch's :default arm verbatim (chunk.cljc:68), over unhinted integer readers so the row prices
;; the Double conversion's availability and cost, not the hints again.
(defn- uu8  [b i] (bit-and (aget b i) 0xFF))
(defn- uu16 [b i] (bit-or (uu8 b i) (bit-shift-left (uu8 b (inc i)) 8)))
(defn- uu32 [b i] (bit-or (uu16 b i) (bit-shift-left (uu16 b (+ i 2)) 16)))
(defn- ri64 [b i] (bit-or (uu32 b i) (bit-shift-left (uu32 b (+ i 4)) 32)))
(defn- rf64 ^double [^bytes b ^long i] (Double/longBitsToDouble (ri64 b i)))
(defn D-f64 [b n] (loop [i 0 s 0.0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (+ s (rf64 b j)))) s)))
(defn fill [k f] (let [a (byte-array k)] (loop [i 0] (when (< i k) (aset-byte a i (f i)) (recur (inc i)))) a))
(let [n 20000 b (fill 4096 (fn [i] 0))]
  (bench "Eve rf64, (Double/longBitsToDouble (ri64 b i)), all-zero bytes" D-f64 b n))
