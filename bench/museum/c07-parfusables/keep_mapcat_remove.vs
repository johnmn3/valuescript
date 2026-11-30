(ns museum.keep-mapcat-remove)
;; c07 injest parfusable: keep, mapcat, remove, take-while and dedupe in one ->> chain over a vector.
;; args: <n>

(defn run [n]
  (let [xs (vec (range n))]
    (->> xs
         (keep #(when (pos? (mod % 7)) (* 3 %)))
         (mapcat (fn [x] [x (inc x)]))
         (remove #(zero? (mod % 5)))
         (map #(mod % 101))
         dedupe
         (take-while #(< % 1000))
         (reduce + 0))))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
