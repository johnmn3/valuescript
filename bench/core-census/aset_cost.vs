;; L09 C14: `aset` casts a primitive array's element to the array's kind (core.vs prog-h-aset-coerce: VSv1's typed views and
;; Clojure's reflective aset both store the converted value), which puts one more call on `aset`'s path. This is the hot
;; loop that cost measures (nqueen-shaped: an int array written in a tight loop). Run on the committed builder (the old
;; body) and on a builder carrying core.vs (the new one); the two numbers are the report.
;;
;;   vs run vs/bench/core-census/aset_cost.vs     (prints: label ms ns/op)
(ns aset-cost)

(defn timed [label n f]
  (let [t0 (System/nanoTime)
        _ (f)
        ms (/ (- (System/nanoTime) t0) 1000000.0)]
    (println label ms (/ (* ms 1000000.0) n))))

(defn fill-int [a n] (loop [i 0] (when (< i n) (aset a (rem i 1000) i) (recur (inc i)))))
(defn fill-obj [a n] (loop [i 0] (when (< i n) (aset a (rem i 1000) i) (recur (inc i)))))
(defn fill-dbl [a n] (loop [i 0] (when (< i n) (aset a (rem i 1000) 1.5) (recur (inc i)))))

(let [n 2000000]
  (dotimes [r 3]
    (timed "aset int-array" n (fn [] (fill-int (int-array 1000) n)))
    (timed "aset object-array" n (fn [] (fill-obj (make-array 1000) n)))
    (timed "aset double-array" n (fn [] (fill-dbl (double-array 1000) n)))))
