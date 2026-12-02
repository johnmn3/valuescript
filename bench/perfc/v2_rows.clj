;; v2_rows — bench seat, Q3 validation probe #2 (not a scoreboard row file). After Perf-C's views landed (main
;; 87094f05d3) record-new, record-field and lazy-map-reduce read like an empty loop on the leg (1.0 / 0.8 / 1.4 ns): the
;; signature of the three rows fixed on 12-02. Each row as written, beside versions that (c) make the value depend on i
;; and consume it, (e) carry it to the next iteration, (a) STORE it in an atom (the value must exist on either side),
;; and — for the read — take the record as an argument or alternate between two.
;; (A first cut stored into an object-array slot. On native at n = 100,000 that run ended "out of memory: no memory
;; left in the slab, building a vector": a value replaced in an array slot is not freed — runs-2026-12-02/v2/
;; vs-native-run1-oom.txt. The atom is the store whose write frees what it replaces.)
;;   VS:   bin/vs run bench/perfc/v2_rows.clj 100000        JVM: clojure -M -i v2_rows.clj -e '(perfc.v2-rows/-main "1000000")'
(ns perfc.v2-rows)

(defn f1 [x] (+ x 3))
(defrecord R [a b])

(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))

;; record-field: as written (the record a let constant) · the record an argument made at run time · one of two
;; run-time records chosen by i (so the read cannot leave the loop)
(defn record-field [n] (let [r (R. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc))))
(defn record-field-arg [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn record-field-bi [n r1 r2] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a (if (even? i) r1 r2)))) acc)))

;; record-new: as written (reads :b, the constant 2) · consumed (reads :a = i) · carried · stored
(defn record-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b (R. i 2)))) acc)))
(defn record-new-c [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a (R. i 2)))) acc)))
(defn record-new-e [n] (loop [i 0 r (R. 0 0)] (if (< i n) (recur (inc i) (R. i (:a r))) (+ (:a r) (:b r)))))
(defn record-new-a [n] (let [a (atom nil)] (loop [i 0] (if (< i n) (do (reset! a (R. i 2)) (recur (inc i))) (:a @a)))))

;; the two allocation rows fixed on 12-02 (carried), and stored in an atom; a bare (reset! a i) to subtract
(defn alloc-vec2 [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn alloc-vec2-a [n] (let [a (atom nil)] (loop [i 0] (if (< i n) (do (reset! a [i i]) (recur (inc i))) (nth @a 0)))))
(defn alloc-map2 [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))
(defn alloc-map2-a [n] (let [a (atom nil)] (loop [i 0] (if (< i n) (do (reset! a {:a i :b i}) (recur (inc i))) (:a @a)))))
(defn atom-reset-only [n] (let [a (atom nil)] (loop [i 0] (if (< i n) (do (reset! a i) (recur (inc i))) @a))))

;; lazy-map-reduce: as written · an element function no closed form can replace · over a real vector
(defn lazy-map-reduce [n] (reduce + 0 (map f1 (range n))))
(defn lazy-map-reduce-x [n] (reduce + 0 (map (fn [x] (bit-xor x (bit-shift-right x 3))) (range n))))
(defn lazy-map-reduce-v [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc (map f1 v))) acc)))
(defn vec-reduce [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc v)) acc)))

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
        r1 (R. (+ 5 (rem n 1)) 2)          ;; made at run time: {:a 5 :b 2}
        r2 (R. (+ 7 (rem n 1)) 3)]
    (row "long-add" n #(long-add n))
    (row "record-field" n #(record-field n))
    (row "record-field-arg" n #(record-field-arg n r1))
    (row "record-field-bi" n #(record-field-bi n r1 r2))
    (row "record-new" n #(record-new n))
    (row "record-new-c" n #(record-new-c n))
    (row "record-new-e" n #(record-new-e n))
    (row "record-new-a" n #(record-new-a n))
    (row "alloc-vec2" n #(alloc-vec2 n))
    (row "alloc-vec2-a" n #(alloc-vec2-a n))
    (row "alloc-map2" n #(alloc-map2 n))
    (row "alloc-map2-a" n #(alloc-map2-a n))
    (row "atom-reset-only" n #(atom-reset-only n))
    (row "lazy-map-reduce" n #(lazy-map-reduce n))
    (row "lazy-map-reduce-x" n #(lazy-map-reduce-x n))
    (row "lazy-map-reduce-v" n #(lazy-map-reduce-v n v))
    (row "vec-reduce" n #(vec-reduce n v))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
