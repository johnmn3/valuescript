;; kostya-matmul — Track 2 port of vs/bench/kostya/matmul.js.
;; Variant: rules-faithful — the original's algorithm (flat
;; row-major matrices, B transposed, dot products k ascending)
;; over VS double arrays.
(ns kostya-matmul)

(defn mat-gen [n seed]
  (let [m (double-array (* n n))
        tmp (/ seed n n)]
    (loop [i 0]
      (when (< i n)
        (loop [j 0]
          (when (< j n)
            (aset m (+ (* i n) j) (* tmp (- i j) (+ i j)))
            (recur (inc j))))
        (recur (inc i))))
    m))

(defn mat-mul [a b n]
  (let [c (double-array (* n n))
        bt (double-array (* n n))]
    (loop [i 0]
      (when (< i n)
        (loop [j 0]
          (when (< j n)
            (aset bt (+ (* i n) j) (aget b (+ (* j n) i)))
            (recur (inc j))))
        (recur (inc i))))
    (loop [i 0]
      (when (< i n)
        (let [row-a (* i n)]
          (loop [j 0]
            (when (< j n)
              (let [row-bt (* j n)]
                (aset c (+ row-a j)
                      (loop [k 0 sum 0.0]
                        (if (< k n)
                          (recur (inc k) (+ sum (* (aget a (+ row-a k)) (aget bt (+ row-bt k)))))
                          sum))))
              (recur (inc j))))
          (recur (inc i)))))
    c))

(defn calc [n-in]
  (let [n (bit-shift-left (bit-shift-right n-in 1) 1)
        a (mat-gen n 1.0)
        b (mat-gen n 2.0)
        c (mat-mul a b n)
        sum (loop [i 0 s 0.0]
              (if (< i (* n n)) (recur (inc i) (+ s (aget c i))) s))]
    [(aget c (+ (* (quot n 2) n) (quot n 2))) sum]))

(def args (filter #(not= "--" %) *command-line-args*))
(def n (if (seq args) (parse-long (first args)) 1500))
(def result (calc n))
(println (format "center %.10f" (first result)))
(println (format "sum %.10f" (second result)))
