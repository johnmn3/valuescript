(ns perfc.loop-floor-rows)
;; Perf-C probe: what makes a plain counted loop cost ~200 ns an iteration in prim_rows.clj and ~1 ns in fuse_rows.vs.
;; One variable a row: where the bound comes from, and what the loop body adds.  args: <n as text>
;; VS_ENGINE=wasmtime VS_MAX_THREADS=1 vs run bench/perfc/loop_floor_rows.vs 100000

(defn sum-to [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn sum-to-long [n] (let [n (long n)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc))))
(defn sum-lit [] (loop [i 0 acc 0] (if (< i 100000) (recur (inc i) (+ acc i)) acc)))
(defn dsum-to [n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x 1.5)) x)))
(defn dsum-lit [] (loop [i 0 x 0.0] (if (< i 100000) (recur (inc i) (+ x 1.5)) x)))
(defn dmul-lit [] (loop [i 0 x 0.25] (if (< i 100000) (recur (inc i) (+ (* x 0.999) 0.5)) x)))

(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        _ (vs.core/start-alloc-tracking)
        r (g)
        allocs (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/op" (/ (double allocs) n))))

(let [s (first *command-line-args*)
      a (parse-long s)
      b (Long/parseLong s)
      c (Integer/parseInt s)]
  (println "TYPES parse-long" (type a) "Long/parseLong" (type b) "Integer/parseInt" (type c) "= ?" (= a b c))
  (row "sum-to/parse-long" a #(sum-to a))
  (row "sum-to/Long.parseLong" a #(sum-to b))
  (row "sum-to/Integer.parseInt" a #(sum-to c))
  (row "sum-to-long/Long.parseLong" a #(sum-to-long b))
  (row "sum-lit" a #(sum-lit))
  (row "dsum-to/parse-long" a #(dsum-to a))
  (row "dsum-lit" a #(dsum-lit))
  (row "dmul-lit" a #(dmul-lit))
  (println "DONE"))
