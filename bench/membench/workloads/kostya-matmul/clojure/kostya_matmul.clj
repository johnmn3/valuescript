;; kostya-matmul — Track 2 port of vs/bench/kostya/matmul.js.
;; Variant: rules-faithful — the original's algorithm verbatim
;; (flat row-major double arrays, B transposed, dot products k
;; ascending).
;;
;; Run: clojure -M kostya_matmul.clj [n]

(ns kostya-matmul)

(defn mat-gen [n seed]
      (let [m (double-array (* n n))
            tmp (/ seed n n)]
           (dotimes [i n]
                    (dotimes [j n]
                             (aset m (+ (* i n) j) (* tmp (- i j) (+ i j)))))
           m))

(defn mat-mul [^doubles a ^doubles b n]
      (let [c (double-array (* n n))
            bt (double-array (* n n))]
           (dotimes [i n]
                    (dotimes [j n]
                             (aset bt (+ (* i n) j) (aget b (+ (* j n) i)))))
           (dotimes [i n]
                    (let [row-a (* i n)]
                         (dotimes [j n]
                                  (let [row-bt (* j n)]
                                       (aset c (+ row-a j)
                                             (loop [k 0 sum 0.0]
                                                   (if (< k n)
                                                       (recur (inc k) (+ sum (* (aget a (+ row-a k)) (aget bt (+ row-bt k)))))
                                                       sum)))))))
           c))

(defn calc [n-in]
      (let [n (bit-shift-left (bit-shift-right n-in 1) 1)
            a (mat-gen n 1.0)
            b (mat-gen n 2.0)
            c (mat-mul a b n)
            sum (loop [i 0 s 0.0]
                      (if (< i (* n n)) (recur (inc i) (+ s (aget c i))) s))]
           [(aget c (+ (* (quot n 2) n) (quot n 2))) sum]))

(defn -main [& args]
      (let [n (if (seq args) (Integer/parseInt (first args)) 1500)
            [center sum] (calc n)]
           (println (format "center %.10f" center))
           (println (format "sum %.10f" sum))))

(apply -main *command-line-args*)
