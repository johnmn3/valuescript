(ns perfc.vec-read-rows)
;; Perf-C probe, unit 2 step 2: the vector READ split — the index box (an index >= 65,536 is an INT32 block), core's nth
;; dispatch, the kernel row, the trie's depth — against a typed array's read. args: <runs>. Every row does m reads.
;; VS_MAX_THREADS=1 VS_PAR=0 VS_F6=0 vs run bench/perfc/vec_read_rows.vs 5

(defn nth-lo [v m] (loop [i 0 c 0] (if (< i m) (recur (inc i) (if (nil? (nth v i)) c (inc c))) c)))
(defn nth-hi [v m] (loop [i 0 c 0] (if (< i m) (recur (inc i) (if (nil? (nth v (+ i 70000))) c (inc c))) c)))
(defn row-lo [v m] (loop [i 0 c 0] (if (< i m) (recur (inc i) (if (nil? (vs.core/vector-nth2 v i)) c (inc c))) c)))
(defn row-hi [v m] (loop [i 0 c 0] (if (< i m) (recur (inc i) (if (nil? (vs.core/vector-nth2 v (+ i 70000))) c (inc c))) c)))
(defn nth-leaf [w m] (loop [i 0 c 0] (if (< i m) (recur (inc i) (if (nil? (nth w (bit-and i 31))) c (inc c))) c)))
(defn nth-long-lo [v m] (loop [i 0 acc 0] (if (< i m) (recur (inc i) (+ acc (long (nth v i)))) acc)))
(defn aget-long [a m] (loop [i 0 acc 0] (if (< i m) (recur (inc i) (+ acc (aget a i))) acc)))
(defn count-only [v m] (loop [i 0 c 0] (if (< i m) (recur (inc i) (+ c (count v))) c)))
(defn call-id [v m] (loop [i 0 c 0] (if (< i m) (recur (inc i) (if (nil? (identity v)) c (inc c))) c)))
(defn box-hi [v m] (loop [i 0 c 0] (if (< i m) (recur (inc i) (if (nil? (identity (+ i 70000))) c (inc c))) c)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm m runs g]
  (let [ts (loop [i 0 acc []]
             (if (< i runs)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        _ (vs.core/start-alloc-tracking)
        r (g)
        allocs (reduce + (map :allocs (vs.core/stop-alloc-tracking)))
        per (fn [t] (/ (double t) m))]
    (println "ROW" nm (pr-str r) "med" (per (med ts)) "min" (per (apply min ts)) "max" (per (apply max ts))
             "allocs/el" (/ (double allocs) m))))

(let [runs (parse-long (first *command-line-args*))
      m 30000
      v (vec (range 100000))
      w (vec (range 32))
      a (long-array 30000)]
  (row "nth-lo" m runs #(nth-lo v m))
  (row "nth-hi" m runs #(nth-hi v m))
  (row "row-lo" m runs #(row-lo v m))
  (row "row-hi" m runs #(row-hi v m))
  (row "nth-leaf" m runs #(nth-leaf w m))
  (row "nth-long-lo" m runs #(nth-long-lo v m))
  (row "aget-long" m runs #(aget-long a m))
  (row "count-only" m runs #(count-only v m))
  (row "call-id" m runs #(call-id v m))
  (row "box-hi" m runs #(box-hi v m))
  (println "DONE"))
