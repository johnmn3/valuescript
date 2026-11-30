;; p1_oneshot_gate — Perf-C wave 8, THE ONE-SHOT LITERAL, hand gate 1(a) (no build): what a k-key map literal's
;; intermediates cost. lit-k builds the literal (rt-kvmap-own: k persistent assocs from the empty map, each intermediate
;; root path-copied, sealed and retired). one-k is the FLOOR: ONE assoc making the same final map, onto a (k-1)-entry
;; map held outside the loop. lit-k - one-k is what the k-1 intermediates cost. Rows read by count (honest on this base:
;; the zero-heap bare-source fix is in it) and report allocations an op (start/stop-alloc-tracking, all classes).
;;   VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 … /home/user/bin/probe bin/vs run bench/perfc/p1_oneshot_gate.clj 100000
(ns perfc.p1-oneshot-gate)

(defrecord R [a b])
(defn lit2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i}))) acc)))
(defn one2 [n m1] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (assoc m1 :b i)))) acc)))
(defn lit3 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i :c i}))) acc)))
(defn one3 [n m2] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (assoc m2 :c i)))) acc)))
(defn lit8 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i :c i :d i :e i :f i :g i :h i}))) acc)))
(defn one8 [n m7] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (assoc m7 :h i)))) acc)))
(defn rec-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (R. i 2)))) acc)))
(defn rec-one [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (assoc r :b i)))) acc)))

(defn allocs [f]
  (start-alloc-tracking)
  (f)
  (reduce + 0 (map :allocs (stop-alloc-tracking))))
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        a (allocs g)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/op" (/ (double a) n))))

(defn -main [& args]
  (let [n (parse-long (first args))
        m1 {:a 7} m2 {:a 7 :b 7} m7 {:a 7 :b 7 :c 7 :d 7 :e 7 :f 7 :g 7}
        r (R. 7 7)]
    (row "lit2" n #(lit2 n))
    (row "one2" n #(one2 n m1))
    (row "lit3" n #(lit3 n))
    (row "one3" n #(one3 n m2))
    (row "lit8" n #(lit8 n))
    (row "one8" n #(one8 n m7))
    (row "rec-new" n #(rec-new n))
    (row "rec-one" n #(rec-one n r))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
