;; zh_rows — Perf-C: terminals directly over a BARE fresh source (no pipeline stage), the shape the zero-heap releasing walk
;; (analyzer.vs zh-sp-site / zh-sp-pipe-or-src) takes since the perf landing. ns and allocations an op.
;;   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 [VS_ZH=0] bin/vs run bench/perfc/zh_rows.vs 20000
(ns perfc.zh-rows)

(defn count-vec-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count [i i]))) acc)))
(defn count-map-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i}))) acc)))
(defn count-set-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count #{i (inc i)}))) acc)))
(defn last-vec-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (last [i i]))) acc)))
(defn reduce-vec-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (reduce + 0 [i i]))) acc)))
(defn count-range [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (range 8)))) acc)))
(defn count-vec-call [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (vec (list i i))))) acc)))
(defn count-let [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [v [i i]] (+ acc (count v)))) acc)))

(defn med [v] (nth (vec (sort v)) (quot (count v) 2)))

(defn row [nm n g]
  (g) (g)
  (let [ts (loop [i 0 a []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj a (- t1 t0)))) a))
        _ (vs.core/start-alloc-tracking)
        r (g)
        al (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]
    (println "ROW" nm "ns/op-med" (/ (double (med ts)) n) "allocs/op" (/ (double al) n) "answer" r)))

(let [n (parse-long (first *command-line-args*))]
  (row "count-vec-lit" n #(count-vec-lit n))
  (row "count-map-lit" n #(count-map-lit n))
  (row "count-set-lit" n #(count-set-lit n))
  (row "last-vec-lit" n #(last-vec-lit n))
  (row "reduce-vec-lit" n #(reduce-vec-lit n))
  (row "count-range" n #(count-range n))
  (row "count-vec-call" n #(count-vec-call n))
  (row "count-let" n #(count-let n))
  (println "DONE"))
