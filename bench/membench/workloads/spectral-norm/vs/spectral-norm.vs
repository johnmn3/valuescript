;; spectral-norm — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful (persistent vectors
;; — the way this program is written in VS). Float protocol: same
;; operations, same order as the C reference (naive loops, j
;; ascending; see ../c/spectral-norm.c).
(ns spectral-norm)

(defn a [i j]
  (let [ij (+ i j)]
    (/ 1.0 (double (+ (quot (* ij (inc ij)) 2) i 1)))))

(defn multiply-av [v n]
  (loop [i 0 out []]
    (if (< i n)
      (recur (inc i)
             (conj out (loop [j 0 sum 0.0]
                         (if (< j n)
                           (recur (inc j) (+ sum (* (a i j) (nth v j))))
                           sum))))
      out)))

(defn multiply-atv [v n]
  (loop [i 0 out []]
    (if (< i n)
      (recur (inc i)
             (conj out (loop [j 0 sum 0.0]
                         (if (< j n)
                           (recur (inc j) (+ sum (* (a j i) (nth v j))))
                           sum))))
      out)))

(defn multiply-ata-v [v n]
  (multiply-atv (multiply-av v n) n))

(def args (filter #(not= "--" %) *command-line-args*))
(def n (if (seq args) (parse-long (first args)) 5500))

(def result
  (loop [it 0 u (vec (repeat n 1.0)) v nil]
    (if (< it 10)
      (let [v1 (multiply-ata-v u n)
            u1 (multiply-ata-v v1 n)]
        (recur (inc it) u1 v1))
      [u v])))

(def u (first result))
(def v (second result))
(def uv (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (* (nth u i) (nth v i)))) s)))
(def vv (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (* (nth v i) (nth v i)))) s)))

(println (format "%.9f" (Math/sqrt (/ uv vv))))
