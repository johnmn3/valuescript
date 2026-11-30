(ns sbv-g2-welford)
;; generality probe 2 (not 1BRC): Welford's running mean / variance, state [n mean m2], once as a destructuring loop
;; and once as a self-recurring fn over a destructured accumulator param. Prints both results, allocs, ms.
(defn wl [xs]
  (loop [[n mean m2] [0 0.0 0.0] s (seq xs)]
    (if s
      (let [x (first s) n1 (inc n) d (- x mean) mean1 (+ mean (/ d n1))]
        (recur [n1 mean1 (+ m2 (* d (- x mean1)))] (next s)))
      [n mean (if (> n 1) (/ m2 (dec n)) 0.0)])))
(defn wf [[n mean m2] i lim]
  (if (< i lim)
    (let [x (double (mod (* i 7919) 1000)) n1 (inc n) d (- x mean) mean1 (+ mean (/ d n1))]
      (recur [n1 mean1 (+ m2 (* d (- x mean1)))] (inc i) lim))
    [n mean (if (> n 1) (/ m2 (dec n)) 0.0)]))
(def xs (mapv (fn [i] (double (mod (* i 7919) 1000))) (range 200000)))
(wl [1.0 2.0]) (wf [0 0.0 0.0] 0 2)
(doseq [[k f] [[:loop #(wl xs)] [:fn #(wf [0 0.0 0.0] 0 200000)]]]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime) a (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]
    (println "G2" k (pr-str r) "allocs" a "ms" (quot (- t1 t0) 1000000))))
