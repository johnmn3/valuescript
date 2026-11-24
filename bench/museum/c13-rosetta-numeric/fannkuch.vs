(ns museum.fannkuch)
;; c13 Rosetta / benchmarks-game fannkuch-redux, functional: lazy lexicographic permutations, flips by
;; reversing a prefix (subvec + rseq), max flips and the alternating checksum.
;; args: <n>   units: n! permutations

(defn permutations [s]
  (if (empty? s)
    [[]]
    (for [x s p (permutations (vec (remove #{x} s)))] (into [x] p))))

(defn flips [perm]
  (loop [p perm k 0]
    (let [f (first p)]
      (if (= f 1) k (recur (into (vec (rseq (subvec p 0 f))) (subvec p f)) (inc k))))))

(defn run [n]
  (let [[mx cs cnt] (reduce (fn [[mx cs i] p] (let [f (flips p)] [(max mx f) (if (even? i) (+ cs f) (- cs f)) (inc i)]))
                            [0 0 0] (permutations (vec (range 1 (inc n)))))]
    [[cs mx] cnt]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
