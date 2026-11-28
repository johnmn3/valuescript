(ns museum.seq-combinators)
;; c15 lazy-seq pipelines: interleave, concat, partition, cycle, repeatedly-free iterate, mapcat and distinct
;; composed lazily and consumed once.
;; args: <n>   units: elements

(defn run [n]
  (let [a (map #(* 2 %) (range))
        b (map #(inc (* 3 %)) (range))
        mixed (take n (interleave a b (cycle [7 11 13])))
        windows (partition 3 1 mixed)
        sums (map #(reduce + %) windows)
        tagged (mapcat (fn [s] (if (even? s) [s] [s (- s)])) sums)]
    [[(reduce + tagged) (count (distinct (map #(mod % 1000) tagged))) (last (concat (take 5 mixed) (take-last 2 sums)))] n]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
