(ns museum.welford)
;; c09 allocationless literal tuples (SBV probe g2): Welford running mean/variance with [n mean m2] as loop
;; state, and again as a self-recurring fn over a destructured accumulator param.
;; args: <n>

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

(defn run [n]
  (let [xs (mapv (fn [i] (double (mod (* i 7919) 1000))) (range n))]
    (mapv (fn [[c mean var]] [c (format "%.6f" mean) (format "%.4f" var)]) [(wl xs) (wf [0 0.0 0.0] 0 n)])))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
