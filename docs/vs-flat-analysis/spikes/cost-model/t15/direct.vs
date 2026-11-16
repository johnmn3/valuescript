(ns cm.direct (:require [vs.memstat :as m]))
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
;; The kernel's reader rows called DIRECTLY — no compiled core wrapper, so no scope of the wrapper's and no close that
;; keeps the value into the caller — beside the public fn over the same data. Every index a let-bound raw local, every
;; value nil-tested. (vs.core/vector-nth2 is the row prog--nth--2 calls, core.vs:6177-6181; vs.core/rt-aget1 the row
;; prog--aget--2 calls, core.vs:9480-9484.)
(defn build [k f] (loop [i 0 v (transient [])] (if (< i k) (recur (inc i) (conj! v (f i))) (persistent! v))))
(defn N-pub [v n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (nth v j)) s (inc s)))) s)))
(defn N-row [v n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (vs.core/vector-nth2 v j)) s (inc s)))) s)))
(defn A-pub [a n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (aget a j)) s (inc s)))) s)))
(defn A-row [a n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (vs.core/rt-aget1 a j)) s (inc s)))) s)))
(let [n 200000
      small (build 1024 (fn [i] i))
      big (build 1024 (fn [i] (+ i 100000)))
      dbls (build 1024 (fn [i] (* 1.5 i)))
      vecs (build 1024 (fn [i] [i]))
      da (let [a (double-array 1024)] (loop [i 0] (when (< i 1024) (aset a i (* 1.5 i)) (recur (inc i)))) a)
      ia (let [a (int-array 1024)] (loop [i 0] (when (< i 1024) (aset a i i) (recur (inc i)))) a)
      bn (let [a (byte-array 1024)] (loop [i 0] (when (< i 1024) (aset-byte a i (- (bit-and i 127) 128)) (recur (inc i)))) a)]
  (bench "(nth v j): small ints" N-pub small n)
  (bench "(vs.core/vector-nth2 v j): small ints" N-row small n)
  (bench "(nth v j): stored boxes past 100,000" N-pub big n)
  (bench "(vs.core/vector-nth2 v j): stored boxes past 100,000" N-row big n)
  (bench "(nth v j): stored doubles" N-pub dbls n)
  (bench "(vs.core/vector-nth2 v j): stored doubles" N-row dbls n)
  (bench "(nth v j): one-item vectors" N-pub vecs n)
  (bench "(vs.core/vector-nth2 v j): one-item vectors" N-row vecs n)
  (bench "(aget a j): int-array, small ints" A-pub ia n)
  (bench "(vs.core/rt-aget1 a j): int-array, small ints" A-row ia n)
  (bench "(aget a j): double-array, stored doubles" A-pub da n)
  (bench "(vs.core/rt-aget1 a j): double-array, stored doubles" A-row da n)
  (bench "(aget a j): byte-array, negative bytes" A-pub bn n)
  (bench "(vs.core/rt-aget1 a j): byte-array, negative bytes" A-row bn n))
