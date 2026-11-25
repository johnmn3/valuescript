(ns museum.interleave-pairs)
;; c20 lazy-chain fusion: interleave two infinite lazy seqs, pair them with partition 2, combine, take n.
;; args: <n>

(defn run [n]
  (->> (interleave (map #(* % %) (range)) (map #(* 3 %) (range)))
       (partition 2)
       (map (fn [[a b]] (mod (- a b) 1000)))
       (take n)
       (reduce + 0)))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
