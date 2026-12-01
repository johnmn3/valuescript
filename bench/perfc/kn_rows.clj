(ns perfc.kn-rows)
;; kernel-next's proof rows (P4b Part A + P1 Parts B, C): ns an op (one timed run after a warm-up) and blocks claimed an
;; op (start/stop-alloc-tracking, a second run). args: <n>
;;   served2   (count {:a i :b i}) — the in-frame view serves it: nothing built
;;   esc2      a 2-key literal that escapes (the loop keeps it) — P1's one-shot builds it
;;   esc8      an 8-key literal that escapes
;;   rec       record-new's shape, (:b (R. i 2))
;;   map-assoc prim_rows' map-assoc (an assoc onto a map of up to 1,000 keys)
;;   vec-assoc prim_rows' vec-assoc (an assoc into a 1,000-element vector)
(defrecord R [a b])
(defn served2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i}))) acc)))
(defn esc2 [n] (loop [i 0 m nil] (if (< i n) (recur (inc i) {:a i :b i}) m)))
(defn esc8 [n] (loop [i 0 m nil] (if (< i n) (recur (inc i) {:a i :b i :c i :d i :e i :f i :g i :h i}) m)))
(defn rec [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b (R. i 2)))) acc)))
(defn map-assoc [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn claims [f]
  (start-alloc-tracking)
  (f)
  (reduce + 0 (map :allocs (stop-alloc-tracking))))
(defn per [d n] (/ (double (long (* 100 (/ (double d) n)))) 100.0))
(defn row [nm n g]
  (g)
  (let [t0 (System/nanoTime) r (g) t1 (System/nanoTime) c (claims g)]
    (println "ROW" nm "ns/op" (per (- t1 t0) n) "allocs/op" (per c n) "=" (pr-str (if (map? r) (count r) r)))))
(let [n (parse-long (first *command-line-args*))
      v (vec (range 1000))]
  (row "served2" n #(served2 n))
  (row "esc2" n #(esc2 n))
  (row "esc8" n #(esc8 n))
  (row "rec" n #(rec n))
  (row "map-assoc" n #(map-assoc n))
  (row "vec-assoc" n #(vec-assoc n v)))
