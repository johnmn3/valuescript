;; alloc_rows — Perf-C: the two literal rows of prim_rows that got slower between the old shipped pair f7a16406 and
;; the perf landing's pair 4ce95931 (agent P1's paired receipts: alloc-vec2 2,290-3,979 -> 44,836-46,220 ns,
;; alloc-map2 17,507-18,636 -> 110,705-116,536), alone, with allocations, so a builder or a switch can be named.
;;   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=<pair>] [VS_ZH=0 | VS_F1=0 | …] bin/vs run bench/perfc/alloc_rows.vs 20000
(ns perfc.alloc-rows)

(defn alloc-vec2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count [i i]))) acc)))
(defn alloc-map2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i}))) acc)))
(defn vec-nth2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth [i i] 1))) acc)))
(defn vec-let2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [v [i i]] (+ acc (count v)))) acc)))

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
  (row "alloc-vec2" n #(alloc-vec2 n))
  (row "alloc-map2" n #(alloc-map2 n))
  (row "vec-nth2" n #(vec-nth2 n))
  (row "vec-let2" n #(vec-let2 n))
  (println "DONE"))
