(ns museum.transduce-xf)
;; c07 injest parfusable, written as the transducer x>> produces: transduce / into with a comp of map, filter,
;; map-indexed, take-nth, distinct.
;; args: <n>

(def xf (comp (map #(mod (* % 2654435761) 1000000))
              (filter #(< (mod % 10) 7))
              (map-indexed (fn [i x] (+ i x)))
              (take-nth 3)))

(defn run [n]
  [(transduce xf + 0 (range n))
   (count (into [] (comp xf (map #(mod % 5000)) (distinct)) (range n)))])

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
