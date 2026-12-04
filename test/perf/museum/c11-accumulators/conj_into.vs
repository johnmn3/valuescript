(ns museum.conj-into)
;; c11 transient-able accumulators: reduce conj into a vector, into [] with a map, and a vector built by
;; repeated conj in a loop; nothing else sees the vector while it grows.
;; args: <n>

(defn run [n]
  (let [a (reduce conj [] (map #(* 3 %) (range n)))
        b (into [] (map #(mod % 97)) (range n))
        c (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (bit-xor i 5))) v))]
    [(count a) (peek a) (reduce + b) (nth c (quot n 2))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
