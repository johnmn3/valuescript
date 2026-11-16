(ns cm.keep (:require [vs.memstat :as m]))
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
;; when does a read materialize the caller's scope? Every index is a let-bound raw local; every row is nil-tested.
(declare kid)
(deftype Bx [^:ref held ^:int32 n])
(defn build [k f] (loop [i 0 v (transient [])] (if (< i k) (recur (inc i) (conj! v (f i))) (persistent! v))))
(defn K-nth [v n] (loop [i 0 s 0] (if (< i n) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (nth v j)) s (inc s)))) s)))
(defn K-kid [x n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (kid x)) s (inc s))) s)))
(defn K-ref [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (.-held r)) s (inc s))) s)))
(defn K-kw  [m n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (:a m)) s (inc s))) s)))
(defn kid [x] x)

(let [n 200000
      small (build 1024 (fn [i] i))
      big (build 1024 (fn [i] (+ i 100000)))
      dbls (build 1024 (fn [i] (* 1.5 i)))
      strs (build 1024 (fn [i] (str "s" i)))
      kws (build 1024 (fn [i] :k))
      lits (build 1024 (fn [i] "station"))
      vecs (build 1024 (fn [i] [i]))]
  (bench "nth: elements 0..1023 (the table's boxes)" K-nth small n)
  (bench "nth: elements past 100,000 (stored boxes)" K-nth big n)
  (bench "nth: elements doubles (stored boxes)" K-nth dbls n)
  (bench "nth: elements built strings" K-nth strs n)
  (bench "nth: elements the keyword :k" K-nth kws n)
  (bench "nth: elements the literal string \"station\"" K-nth lits n)
  (bench "nth: elements one-item vectors" K-nth vecs n)
  (bench "real call answering its argument: a small int" K-kid 7 n)
  (bench "real call answering its argument: a stored box (100000)" K-kid (nth big 5) n)
  (bench "real call answering its argument: a vector" K-kid small n)
  (bench "real call answering its argument: a keyword" K-kid :k n)
  (bench "kernel row answering a stored vector: a struct's ref field" K-ref (Bx. small 1) n)
  (bench "(:a m) of a one-key map holding a vector" K-kw {:a small} n))
