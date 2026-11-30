(ns museum.update-in-nested)
;; c11 transient-able accumulators: a two-level map grown by reduce update-in with fnil, then assoc-in marks.
;; args: <n>

(defn run [n]
  (let [m (reduce (fn [m i] (update-in m [(mod i 13) (mod (* i 7) 11)] (fnil + 0) i)) {} (range n))
        marked (reduce (fn [m k] (assoc-in m [k :seen] true)) m (range 13))]
    [(get-in m [3 4]) (count (get m 5)) (reduce + (map count (vals marked)))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
