;; mm_ops.vs — stream 3: the runtime operations matmul's hot function calls (it compiles identically on CP18 and probe
;; pair 8 — 1,067 instructions, 107 calls — yet runs ~16 % slower on pair 8), each timed in ns a pass: a double read
;; from a nested array (aget (aget c i) j), a double written there (aset), the sum loop's add of products, a fresh
;; double box. Compiled by both pairs, run alone.
(ns mm-ops)
(def n (or (parse-long (or (first *command-line-args*) "")) 2000000))
(defn timed [label thunk]
  (let [t0 (System/nanoTime) r (thunk) t1 (System/nanoTime)]
    (println label (quot (- t1 t0) n) "ns/pass" "->" r)))
(def m (into-array (map (fn [_] (double-array 100 1.5)) (range 100))))
(timed "aget-aget" (fn [] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (aget (aget m (mod i 100)) (mod i 97)))) s))))
(timed "aset" (fn [] (loop [i 0] (if (< i n) (do (aset (aget m (mod i 100)) (mod i 97) (* 1.0 i)) (recur (inc i))) i))))
(timed "mul-add" (fn [] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (* 1.5 (double i)))) s))))
(timed "let-scope" (fn [] (loop [i 0 s 0] (if (< i n) (recur (inc i) (let [x (aget (aget m 1) 2)] (if (> x 0.0) (inc s) s))) s))))
