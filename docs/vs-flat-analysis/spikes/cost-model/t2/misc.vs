(ns cm.misc (:require [vs.memstat :as m]))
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
(defn build-longs [k] (loop [i 0 v (transient [])] (if (< i k) (recur (inc i) (conj! v i)) (persistent! v))))
;; ---- arrays ----
(defn L-agi-nil  [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (aget a (bit-and i 1023))) s (inc s))) s)))
(defn L-agi-sum  [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (aget a (bit-and i 1023)))) s)))
(defn L-agd-nil  [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (aget a (bit-and i 1023))) s (inc s))) s)))
(defn L-agd-sum  [a n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (aget a (bit-and i 1023)))) s)))
(defn L-aset-s   [a n] (loop [i 0] (if (< i n) (do (aset a (bit-and i 1023) (bit-and i 255)) (recur (inc i))) 0)))
(defn L-aset-b   [a n] (loop [i 0] (if (< i n) (do (aset a (bit-and i 1023) (+ i 100000)) (recur (inc i))) 0)))
(defn L-aset-d   [a n] (loop [i 0] (if (< i n) (do (aset a (bit-and i 1023) 2.5) (recur (inc i))) 0)))
(defn L-alen     [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (alength a))) s)))
;; ---- strings ----
(defn L-cc       [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (bit-and i 1023)))) a)))
(defn L-cc-nil   [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (nil? (.charCodeAt s (bit-and i 1023))) a (inc a))) a)))
(defn L-len      [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.-length s))) a)))
(defn L-count    [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (count s))) a)))
;; ---- seq step ----
(defn L-seq      [v n] (loop [xs (seq v) s 0] (if xs (recur (next xs) (if (nil? (first xs)) s (inc s))) s)))
(defn L-seq-sum  [v n] (loop [xs (seq v) s 0] (if xs (recur (next xs) (+ s (first xs))) s)))
(defn L-first    [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (first v)) s (inc s))) s)))
(defn L-count-v  [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (count v))) s)))
;; ---- allocation alone ----
(defn L-vec1     [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? [i]) s (inc s))) s)))
(defn L-box      [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (identity (+ i 100000))) s (inc s))) s)))

(let [n 200000
      ia (int-array 1024)
      da (double-array 1024)
      s (apply str (repeat 8000 "abcdefgh"))
      v (build-longs 20000)]
  (loop [i 0] (when (< i 1024) (aset ia i i) (aset da i (* 1.5 i)) (recur (inc i))))
  (bench "aget int-array, nil-tested" L-agi-nil ia n)
  (bench "aget int-array + sum" L-agi-sum ia n)
  (bench "aget double-array, nil-tested" L-agd-nil da n)
  (bench "aget double-array + double sum" L-agd-sum da n)
  (bench "aset int-array, small value" L-aset-s ia n)
  (bench "aset int-array, value past 4096" L-aset-b ia n)
  (bench "aset double-array, 2.5" L-aset-d da n)
  (bench "alength + sum" L-alen ia n)
  (bench ".charCodeAt + sum (rung)" L-cc s n)
  (bench ".charCodeAt, nil-tested" L-cc-nil s n)
  (bench ".-length + sum" L-len s n)
  (bench "count of a string + sum" L-count s n)
  (bench "seq step: first + next over a 20,000 vector, nil-tested" L-seq v 20000)
  (bench "seq step: first + next + boxed sum" L-seq-sum v 20000)
  (bench "first of a vector, nil-tested" L-first v n)
  (bench "count of a vector + sum" L-count-v v n)
  (bench "[i] one-item vector built and dropped" L-vec1 nil n)
  (bench "(identity (+ i 100000)) one fresh box" L-box nil n))
