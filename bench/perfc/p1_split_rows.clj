;; p1_split_rows — Perf-C wave 8, unit P1: THE SPLIT of each P1 row into its own mechanism and the boxed add around it.
;; prim_rows.clj's rows add each answer into acc, (+ acc x) over a boxed x — M4 (PLAN §2: 615 ns an untyped add). These
;; rows read the same operation and test it with nil? instead, so the row is the operation (plus the loop and its scope).
;;   VS:   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p1_split_rows.clj 100000
(ns perfc.p1-split-rows)

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] x))
(defrecord R [a b])
(deftype S [a b])
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [x] 1)
(defmethod mm :b [x] 2)

(defn loop-only [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? i) acc (inc acc))) acc)))
(defn boxed-add [n] (let [x (identity 5)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc x)) acc))))
(defn record-new-nil [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (R. i 2)) acc (inc acc))) acc)))
(defn struct-new-nil [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (S. i 2)) acc (inc acc))) acc)))
(defn record-field-nil [n] (let [r (R. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (:a r)) acc (inc acc))) acc))))
(defn struct-field-nil [n] (let [s (S. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (.-a s)) acc (inc acc))) acc))))
(defn kw-lookup-nil [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (:b m)) acc (inc acc))) acc))))
(defn protocol-nil [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (pm t 1)) acc (inc acc))) acc))))
(defn multimethod-nil [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (mm (if (even? i) a b))) acc (inc acc))) acc))))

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
  (let [n (parse-long (first args))]
    (row "loop-only" n #(loop-only n))
    (row "boxed-add" n #(boxed-add n))
    (row "record-new-nil" n #(record-new-nil n))
    (row "struct-new-nil" n #(struct-new-nil n))
    (row "record-field-nil" n #(record-field-nil n))
    (row "struct-field-nil" n #(struct-field-nil n))
    (row "kw-lookup-nil" n #(kw-lookup-nil n))
    (row "protocol-nil" n #(protocol-nil n))
    (row "multimethod-nil" n #(multimethod-nil n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
