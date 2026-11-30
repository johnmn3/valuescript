(ns museum.sum-frequencies)
;; c08 folds: sum, frequencies and max-key over generated data (an LCG sequence via iterate).
;; args: <n>

(defn lcg [x] (mod (+ (* x 1103515245) 12345) 2147483648))

(defn run [n]
  (let [xs (map #(mod (quot % 256) 1000) (take n (iterate lcg 42)))
        freqs (frequencies xs)]
    [(reduce + xs) (count freqs) (key (apply max-key val (sort freqs))) (take 5 (sort-by (fn [[k v]] [(- v) k]) freqs))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
