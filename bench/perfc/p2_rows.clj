;; p2_rows — wave-8 P2's hand gate: where an array / vector read in a typed loop spends its time. The rows of
;; prim_rows.clj (aget-long, aset-long, vec-nth) beside the same loop with the index in other shapes: bound by a let
;; (a rung local), a bit op (one i64 instruction), and the read's value fed to a long without the loop's rem.
;;   VS:   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_rows.clj 100000
;;   JVM:  clojure -M -i bench/perfc/p2_rows.clj -e '(perfc.p2-rows/-main "1000000")'
(ns perfc.p2-rows)

(defn aget-rem [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn aget-let [n ^longs a] (loop [i 0 acc 0] (if (< i n) (let [j (rem i 1000)] (recur (inc i) (+ acc (aget a j)))) acc)))
(defn aget-mask [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (bit-and i 511)))) acc)))
(defn aset-rem [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (aget a 999))))
(defn aset-let [n ^longs a] (loop [i 0] (if (< i n) (let [j (rem i 1000)] (aset a j i) (recur (inc i))) (aget a 999))))
(defn aset-mask [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (bit-and i 511) i) (recur (inc i))) (aget a 511))))
(defn aset-small [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (bit-and i 511) 7) (recur (inc i))) (aget a 511))))
(defn vec-nth-rem [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn vec-nth-mask [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (bit-and i 511)))) acc)))
(defn rem-only [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (rem i 1000))) acc)))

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
        a (long-array 1000)
        b (long-array 1000)]
    (loop [i 0] (if (< i 1000) (do (aset a i (* i 3)) (recur (inc i))) nil))
    (row "rem-only" n #(rem-only n))
    (row "aget-rem" n #(aget-rem n a))
    (row "aget-let" n #(aget-let n a))
    (row "aget-mask" n #(aget-mask n a))
    (row "aset-rem" n #(aset-rem n b))
    (row "aset-let" n #(aset-let n b))
    (row "aset-mask" n #(aset-mask n b))
    (row "aset-small" n #(aset-small n b))
    (row "vec-nth-rem" n #(vec-nth-rem n v))
    (row "vec-nth-mask" n #(vec-nth-mask n v))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
