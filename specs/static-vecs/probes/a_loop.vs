(ns sbv-a-loop)
;; loop state as a literal vector destructured by the binding, recur passes literals
(defn f [n]
  (loop [[a b c d] [0 0 1000000000 0] i 0]
    (if (< i n)
      (recur [(+ a i) (max b i) (min c i) (inc d)] (inc i))
      (+ a b c d))))
(defn g [n]
  (loop [i 0 acc 0]
    (if (< i n)
      (let [[p q] [(+ i 1) (* i 2)]] (recur (inc i) (+ acc p q)))
      acc)))
(f 10) (g 10)
(vs.core/start-alloc-tracking)
(def r1 (f 100000))
(def a1 (reduce + (map :allocs (vs.core/stop-alloc-tracking))))
(vs.core/start-alloc-tracking)
(def r2 (g 100000))
(def a2 (reduce + (map :allocs (vs.core/stop-alloc-tracking))))
(def t0 (System/nanoTime))
(def r3 (f 1000000))
(def t1 (System/nanoTime))
(def r4 (g 1000000))
(def t2 (System/nanoTime))
(println "loop-vec" r1 "allocs/100k" a1 "| let-vec" r2 "allocs/100k" a2)
(println "loop-vec 1M" r3 "ms" (quot (- t1 t0) 1000000) "| let-vec 1M" r4 "ms" (quot (- t2 t1) 1000000))
