(ns museum.f6d-l3v)
;; step 2 decomposition: mfs 3 stages over a prebuilt VECTOR source (built outside the
;; measured thunk), ->> spelling.
;; args: <n>

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      src (vec (range n))
      [r allocs ns] (measure #(->> src
                                   (map #(* % %))
                                   (filter even?)
                                   (map #(mod % 1000003))
                                   (reduce +)))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
