;; v1_rows — bench seat, Q3 validation probe (not a landing file). The three rows that read ~0.008 ns on the native
;; engine, beside candidate versions whose every iteration's value depends on i and whose answer depends on every
;; iteration's value (so no compiler may fold the loop to a closed form). Same harness as prim_rows.clj.
;;   VS:   bin/vs run v1_rows.clj 100000        JVM: clojure -M -i v1_rows.clj -e '(perfc.v1-rows/-main "1000000")'
(ns perfc.v1-rows)

(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
;; as in prim_rows.clj
(defn kw-lookup [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc))))
(defn alloc-vec2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count [i i]))) acc)))
(defn alloc-map2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i}))) acc)))
;; consumed: the map arrives as an argument built at run time (its contents unknown to the compiler of this fn)
(defn kw-lookup-c [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
;; consumed: the built value's fields are read back, and they depend on i and on the running answer
(defn alloc-vec2-c [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [v [i acc]] (+ (nth v 0) (nth v 1)))) acc)))
(defn alloc-map2-c [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m {:a i :b acc}] (+ (:a m) (:b m)))) acc)))
;; escaping: the built value is carried to the next iteration (a loop-carried value no frame-local view can drop)
(defn alloc-vec2-e [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn alloc-map2-e [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))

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
        m3 (zipmap [:a :b :c] (map inc (range 3)))]
    (row "long-add" n #(long-add n))
    (row "kw-lookup" n #(kw-lookup n))
    (row "kw-lookup-c" n #(kw-lookup-c n m3))
    (row "alloc-vec2" n #(alloc-vec2 n))
    (row "alloc-vec2-c" n #(alloc-vec2-c n))
    (row "alloc-vec2-e" n #(alloc-vec2-e n))
    (row "alloc-map2" n #(alloc-map2 n))
    (row "alloc-map2-c" n #(alloc-map2-c n))
    (row "alloc-map2-e" n #(alloc-map2-e n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
