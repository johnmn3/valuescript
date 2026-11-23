;; spectral-norm — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Float protocol:
;; same operations, same order as the C reference (double arrays,
;; naive loops, j ascending).
;;
;; Run: clojure -M spectral_norm.clj [n]

(ns spectral-norm (:require [clojure.math :as math]))

(defn a ^double [^long i ^long j]
      (let [ij (+ i j)]
           (/ 1.0 (double (+ (quot (* ij (inc ij)) 2) i 1)))))

(defn multiply-av [^doubles v ^doubles out]
      (let [n (alength v)]
           (dotimes [i n]
                    (aset out i
                          (loop [j 0 sum 0.0]
                                (if (< j n)
                                    (recur (inc j) (+ sum (* (a i j) (aget v j))))
                                    sum))))))

(defn multiply-atv [^doubles v ^doubles out]
      (let [n (alength v)]
           (dotimes [i n]
                    (aset out i
                          (loop [j 0 sum 0.0]
                                (if (< j n)
                                    (recur (inc j) (+ sum (* (a j i) (aget v j))))
                                    sum))))))

(defn -main [& args]
      (let [n (if (seq args) (Integer/parseInt (first args)) 5500)
            u (double-array n 1.0)
            v (double-array n)
            tmp (double-array n)]
           (dotimes [_ 10]
                    (multiply-av u tmp) (multiply-atv tmp v)
                    (multiply-av v tmp) (multiply-atv tmp u))
           (let [uv (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (* (aget u i) (aget v i)))) s))
                 vv (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (* (aget v i) (aget v i)))) s))]
                (println (format "%.9f" (math/sqrt (/ uv vv)))))))

(apply -main *command-line-args*)
