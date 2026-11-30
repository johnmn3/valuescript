(ns perfc.p4b-direct-shapes)
;; P4b: why alloc-vec2 regressed on the composed pair. The DIRECT rewrite turns (count [i i]) into
;; (let [e0 i e1 i] 2) inside the recur's argument. Hand shapes of each candidate, prim_rows' loop. args: <n>
(defn today [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count [i i]))) acc)))
(defn let-in-arg [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (let [e0 i e1 i] 2))) acc)))
(defn substituted [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc 2)) acc)))
(defn let-outside [n] (loop [i 0 acc 0] (if (< i n) (let [e0 i e1 i] (recur (inc i) (+ acc 2))) acc)))
(defn row [nm n g]
  (g)
  (let [t0 (System/nanoTime) r (g) t1 (System/nanoTime)]
    (println "ROW" nm "ns/op" (/ (double (- t1 t0)) n) "=" r)))
(let [n (parse-long (first *command-line-args*))]
  (dotimes [_ 2]
    (row "today" n #(today n))
    (row "let-in-arg" n #(let-in-arg n))
    (row "substituted" n #(substituted n))
    (row "let-outside" n #(let-outside n))))
