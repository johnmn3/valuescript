;; p2_flat_rows — wave-8 P2 / U5(b) hand gate (PLAN §0.1 @ 24ed98513008): an intermediate collection that does not escape,
;; built PERSISTENT (as the program writes it) against the same loop over a FLAT typed array (elements inline, i64), and
;; U5(a)'s reads: a persistent vector read where the consumer wants a long (vec-nth, vec-reduce). Every flat row takes its
;; arrays as parameters, so on a pair with THE ARRAY EDGE each read / write is one load / store. ns an element.
;;   VS:  VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p2_flat_rows.clj 100000
;;   JVM: clojure -M -i bench/perfc/p2_flat_rows.clj -e '(perfc.p2-flat-rows/-main "1000000")'
(ns perfc.p2-flat-rows)

(defn f1 [x] (+ x 3))
;; persistent intermediates
(defn vec-conj [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn mapv-reduce [n xs] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc (mapv f1 xs))) acc)))
;; the same work over a flat long array (the destination exists; its elements are inline i64)
(defn fill [n ^longs a] (loop [i 0] (if (< i n) (do (aset a i i) (recur (inc i))) (alength a))))
(defn map-into [n ^longs src ^longs dst] (loop [i 0] (if (< i n) (do (aset dst i (+ (aget src i) 3)) (recur (inc i))) n)))
(defn sum [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a i))) acc)))
(defn flat-map-reduce [n ^longs src ^longs dst]
  (loop [k 0 acc 0] (if (< k (quot n 1000)) (do (map-into 1000 src dst) (recur (inc k) (+ acc (sum 1000 dst)))) acc)))
;; U5(a): a persistent vector read where the consumer wants a long
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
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
        xs (vec (range 1000))
        src (long-array 1000)
        dst (long-array 1000)
        big (long-array n)]
    (fill 1000 src)
    (row "vec-conj" n #(vec-conj n))
    (row "flat-fill" n #(fill n big))
    (row "mapv-reduce" n #(mapv-reduce n xs))
    (row "flat-map-reduce" n #(flat-map-reduce n src dst))
    (row "vec-nth" n #(vec-nth n xs))
    (row "vec-reduce" n #(vec-reduce n xs))
    (row "flat-sum" n #(loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (+ acc (sum 1000 src))) acc)))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
