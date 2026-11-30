;; p1_kwprobe_rows — Perf-C wave 8, THE KEYWORD PROBE, step 1 (no build): what of the 697 ns kernel keyword probe
;; (vs.core/rt-hm-get3's keyword arm: program_runtime.vs kw_probe — the text copied to the key scratch, xxh3_128 over it,
;; k_hm_get — inside pg_hm_get_kw's pm_enter / try-table / pm_leave guard) is the hash. The hash's cost grows with the
;; key's text; the rest does not. So: the same probe over keys of 1, 16, 64 and 200 characters (each a key of the map, a
;; hit), a miss, and two kernel rows with no hash as the floor (rt-count, rt-map?). Rows test with nil? (no boxed add).
;;   VS:   VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 /home/user/bin/probe bin/vs run bench/perfc/p1_kwprobe_rows.clj 100000
(ns perfc.p1-kwprobe-rows)

(def k16 (keyword "abcdefghijklmnop"))
(def k64 (keyword (apply str (repeat 64 "q"))))
(def k200 (keyword (apply str (repeat 200 "z"))))

(defn probe-1 [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-hm-get3 m :b nil)) acc (inc acc))) acc)))
(defn probe-16 [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-hm-get3 m k16 nil)) acc (inc acc))) acc)))
(defn probe-64 [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-hm-get3 m k64 nil)) acc (inc acc))) acc)))
(defn probe-200 [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-hm-get3 m k200 nil)) acc (inc acc))) acc)))
(defn probe-miss [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-hm-get3 m :zz nil)) acc (inc acc))) acc)))
(defn floor-count [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-count m)) acc (inc acc))) acc)))
(defn floor-map? [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-map? m)) acc (inc acc))) acc)))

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
        m (assoc {:a 1 :b 2 :c 3} k16 4 k64 5 k200 6)]
    (row "floor-map?" n #(floor-map? n m))
    (row "floor-count" n #(floor-count n m))
    (row "probe-1" n #(probe-1 n m))
    (row "probe-16" n #(probe-16 n m))
    (row "probe-64" n #(probe-64 n m))
    (row "probe-200" n #(probe-200 n m))
    (row "probe-miss" n #(probe-miss n m))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
