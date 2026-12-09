;; p5_seal_rows — wave-8 P5 (seal at the crossing): the graded rows of prim_rows.clj that build collections, beside
;; hand shapes that skip the per-operation seal, to bound what a lazy seal can buy before any kernel is built.
;;   VS: VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run docs/wave8-perf/p5-rig/p5_seal_rows.clj 10000
;; Rows (median and minimum of 5 timed runs after 5 warm-ups, ns an operation):
;;   map-assoc / vec-conj / vec-assoc / alloc-map2 / alloc-vec2 — exactly prim_rows.clj's
;;   map-assoc!  — the same assoc loop on a transient: no per-op root seal (one persistent! at the end)
;;   vec-conj-defer — vec-conj under the existing defer flag (set-defer-seal!, eve.vs THE PENDING VECTOR SEAL): the
;;                    vector already seals lazily there; the gap to vec-conj is the vector's per-op seal
;;   x-eq — `=` of two 1,000-key maps built apart (the crossing, timed so a lazy seal's cost there is visible)
(ns p5-seal-rows)

(defn map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn map-assoc! [n] (loop [i 0 m (transient {})] (if (< i n) (recur (inc i) (assoc! m (rem i 1000) i)) (count (persistent! m)))))
(defn vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn vec-conj-defer [n]
      (let [p #_{:clj-kondo/ignore [:unresolved-symbol]} (set-defer-seal! true)]   ;; a VS builtin (eve.vs THE PENDING VECTOR SEAL)
           (try (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v)))
                (finally (set-defer-seal! p)))))
(defn vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn alloc-vec2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count [i i]))) acc)))
(defn alloc-map2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i}))) acc)))
(defn x-eq [n a b] (loop [i 0 c 0] (if (< i n) (recur (inc i) (if (= a b) (inc c) c)) c)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm n g]
      (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
      (let [ts (loop [i 0 acc []]
                     (if (< i 5)
                         (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
                         acc))
            r (g)]
           (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn -main [& args]
      (let [n (parse-long (first args))
            v (vec (range 1000))
            ma (zipmap (range 1000) (range 1000))
            mb (into {} (map (fn [i] [i i]) (reverse (range 1000))))]
           (row "map-assoc" n #(map-assoc n))
           (row "map-assoc!" n #(map-assoc! n))
           (row "vec-conj" n #(vec-conj n))
           (row "vec-conj-defer" n #(vec-conj-defer n))
           (row "vec-assoc" n #(vec-assoc n v))
           (row "alloc-vec2" n #(alloc-vec2 n))
           (row "alloc-map2" n #(alloc-map2 n))
           (row "x-eq" n #(x-eq n ma mb))
           (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
