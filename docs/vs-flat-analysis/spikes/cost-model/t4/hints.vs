(ns cm.hints (:require [vs.memstat :as m]))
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
(defn build-dbls [k] (loop [i 0 v (transient [])] (if (< i k) (recur (inc i) (conj! v (* 1.5 i))) (persistent! v))))
(defn add-h ^long [^long s ^long x] (+ s x))
(definline add-inl [s x] `(+ ~s ~x))
(defn ^:pure c0p ([] 7) ([x] x))
(defn c0 ([] 7) ([x] x))

;; can a boxed number (nth's answer) be brought into the unboxed rung from source?
(defn H-plain   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (nth v (bit-and i 1023)))) s)))
(defn H-long    [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (long (nth v (bit-and i 1023))))) s)))
(defn H-hint    [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s ^long (nth v (bit-and i 1023)))) s)))
(defn H-let     [v n] (loop [i 0 s 0] (if (< i n) (let [x (long (nth v (bit-and i 1023)))] (recur (inc i) (+ s x))) s)))
(defn H-lethint [v n] (loop [i 0 s 0] (if (< i n) (let [^long x (nth v (bit-and i 1023))] (recur (inc i) (+ s x))) s)))
(defn H-unchk   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (unchecked-add s (nth v (bit-and i 1023)))) s)))
(defn H-int     [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (int (nth v (bit-and i 1023))))) s)))
(defn H-param   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (add-h s (nth v (bit-and i 1023)))) s)))
(defn H-definl  [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (add-inl s (nth v (bit-and i 1023)))) s)))
(defn H-small   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (bit-and (+ s (nth v (bit-and i 1023))) 1023)) s)))
(defn H-loophint [v n] (loop [i (long 0) s (long 0)] (if (< i n) (recur (inc i) (+ s (nth v (bit-and i 1023)))) s)))
(defn H-dbl     [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (double (nth v (bit-and i 1023))))) s)))
(defn H-dblplain [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (nth v (bit-and i 1023)))) s)))
;; ^:pure on the callee
(defn H-c0-nil  [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (c0)) s (inc s))) s)))
(defn H-c0p-nil [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (c0p)) s (inc s))) s)))
;; fresh boxes, one and two an iteration, nothing else
(defn H-box1    [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (c0 (+ i 100000))) s (inc s))) s)))
(defn H-box2    [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (c0 (+ i 100000) (+ i 200000))) s (inc s))) s)))
(defn H-box0    [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (c0 (bit-and i 1023))) s (inc s))) s)))
(defn H-dbox1   [v n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (if (nil? (c0 (* 1.5 i))) s (inc s))) s)))

(let [n 200000
      vl (build-longs 1024)
      vd (build-dbls 1024)]
  (bench "nth + boxed sum (plain)" H-plain vl n)
  (bench "nth + sum, (long (nth …))" H-long vl n)
  (bench "nth + sum, ^long (nth …)" H-hint vl n)
  (bench "nth + sum, (let [x (long (nth …))] …) around the recur" H-let vl n)
  (bench "nth + sum, (let [^long x (nth …)] …) around the recur" H-lethint vl n)
  (bench "nth + sum, unchecked-add" H-unchk vl n)
  (bench "nth + sum, (int (nth …))" H-int vl n)
  (bench "nth + sum through a ^long-hinted helper fn" H-param vl n)
  (bench "nth + sum through a definline" H-definl vl n)
  (bench "nth + boxed sum kept under 1,024 (no fresh box)" H-small vl n)
  (bench "nth + sum, loop locals (long 0)" H-loophint vl n)
  (bench "nth of doubles + sum, (double (nth …))" H-dbl vd n)
  (bench "nth of doubles + sum (plain)" H-dblplain vd n)
  (bench "call0 real, nil-tested" H-c0-nil nil n)
  (bench "call0 real ^:pure, nil-tested" H-c0p-nil nil n)
  (bench "real call, a small int argument (no fresh box)" H-box0 nil n)
  (bench "real call, one int argument past 4,096 (one fresh box)" H-box1 nil n)
  (bench "real call, two int arguments past 4,096 (two fresh boxes)" H-box2 nil n)
  (bench "real call, one double argument (one fresh box)" H-dbox1 nil n))
