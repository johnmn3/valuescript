(ns num-user )
(defn t [label f]
  (f 1000)
  (let [t0 (System/currentTimeMillis) r (f 10000000) t1 (System/currentTimeMillis)]
    (println label (- t1 t0) "ms" r)))
(defn add-long [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn mul-long [n] (loop [i 0 acc 1] (if (< i n) (recur (inc i) (bit-and (* acc 31) 1048575)) acc)))
(defn add-dbl [n] (loop [i 0 acc 0.0] (if (< i n) (recur (inc i) (+ acc 0.5)) acc)))
(defn div-int [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (+ acc (quot 1000000 i))) acc)))
(defn eq-num [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= i 5000) (inc acc) acc)) acc)))
(defn bits [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-xor acc (bit-shift-left i 3))) acc)))
(defn -main [& _]
  (t "add-long" add-long) (t "mul-long" mul-long) (t "add-dbl" add-dbl)
  (t "div-int" div-int) (t "eq-num" eq-num) (t "bits" bits))
(-main)
