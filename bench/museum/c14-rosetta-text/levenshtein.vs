(ns museum.levenshtein)
;; c14 Rosetta Levenshtein distance, the row-by-row DP with vectors (reduce over the second word per row),
;; summed over n generated word pairs.
;; args: <n>   units: pairs

(defn levenshtein [a b]
  (peek (reduce (fn [prev [i ca]]
                  (reduce (fn [row [j cb]]
                            (conj row (min (inc (peek row)) (inc (nth prev (inc j))) (+ (nth prev j) (if (= ca cb) 0 1)))))
                          [(inc i)]
                          (map-indexed vector b)))
                (vec (range (inc (count b))))
                (map-indexed vector a))))

(defn word [i] (apply str (map #(nth "kitensgadr" (mod (quot (* i 7919) %) 10)) [1 3 9 27 81 243 729])))

(defn run [n]
  [[(reduce + (map #(levenshtein (word %) (word (inc %))) (range n))) (levenshtein "kitten" "sitting")] n])

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [[r units] allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" units "allocs" allocs "ns" ns))
