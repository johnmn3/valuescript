(ns museum.record-bodies)
;; c10 records as state: defrecord Body stepped in a loop with assoc / ->Body; two bodies joined by a spring.
;; args: <n>

(defrecord Body [x v m])

(defn step [a b dt]
  (let [f (* -4.0 (- (:x a) (:x b)))
        va (+ (:v a) (* dt (/ f (:m a))))
        vb (- (:v b) (* dt (/ f (:m b))))]
    [(assoc a :x (+ (:x a) (* dt va)) :v va)
     (->Body (+ (:x b) (* dt vb)) vb (:m b))]))

(defn run [n]
  (loop [i 0 a (->Body 1.0 0.0 1.0) b (->Body -1.0 0.0 2.0)]
    (if (< i n)
      (let [[a2 b2] (step a b 0.001)]
        (recur (inc i) a2 b2))
      (mapv #(format "%.6f" %) [(:x a) (:v a) (:x b) (:v b)]))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
