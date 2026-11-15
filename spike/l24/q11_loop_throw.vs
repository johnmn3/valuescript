(ns q11-loop-throw
  "L24 R4 remainder probe: a throw out of a loop body whose carried value is a slab offset (held at each recur — the hold
   the unwinding skips). Pages over 50 rounds, and the counters of one round.")
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(defn classes [s]
  (loop [i 0 acc []]
    (if (< i 16)
      (recur (inc i) (let [a (vs.core/rt-kstat-at s i) f (vs.core/rt-kstat-at s (+ 16 i))]
                       (if (or (> a 0) (> f 0)) (conj acc [i a f (- a f)]) acc)))
      acc)))
(defn tracked [f]
  (vs.core/rt-alloc-track-start)
  (f)
  (let [s (vs.core/rt-alloc-track-stop) r (classes s)]
    (vs.core/rt-kstat-free s)
    r))
(defn lp [] (loop [i 0 acc []] (if (= i 5) (throw (ex-info "x" {:i i})) (recur (inc i) (conj acc (build 10))))))
(defn one [] (try (lp) (catch Exception e (:i (ex-data e)))))
(println "Q11 one" (one))
(println "Q11 pages0" (vs.core/rt-memory-pages))
(loop [i 0] (when (< i 50) (one) (when (= 0 (mod i 10)) (println "Q11 iter" i "pages" (vs.core/rt-memory-pages))) (recur (inc i))))
(println "Q11 pages end" (vs.core/rt-memory-pages))
(println "Q11 tracked one" (tracked (fn [] (one))))
(println "Q11 tracked one" (tracked (fn [] (one))))
