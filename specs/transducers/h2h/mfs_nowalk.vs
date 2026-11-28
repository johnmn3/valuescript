(ns ^{:vs/auto-walk false} museum.map-filter-sum)
;; c07 injest parfusable: a ->> chain of map / filter / map ending in reduce, over a range. x>> / =>> fuse this
;; into one transducer; the compiler should fuse (and parallelise) it with no source change.
;; args: <n>

(defn run [n]
  (->> (range n)
       (map #(* % %))
       (filter even?)
       (map #(mod % 1000003))
       (reduce +)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
