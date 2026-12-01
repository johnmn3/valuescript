;; p1_gate2_rows — Perf-C wave 8, unit P1: the second hand gate — the rows the planned corpus edits would reach, called
;; by hand on the shipped pair: a keyword lookup straight to the kernel's one-probe row (vs.core/rt-hm-get3, the row
;; -c2-get3 ends in for a plain map) on a plain map and on a record, and the multimethod's parts. Rows test with nil?
;; so the boxed add (M4) is not in them.
;;   VS:   VS_ENGINE=wasmtime VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/perfc/p1_gate2_rows.clj 100000
(ns perfc.p1-gate2-rows)

(defrecord R [a b])
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [x] 1)
(defmethod mm :b [x] 2)

(defn hand-hm-get3 [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-hm-get3 m :b nil)) acc (inc acc))) acc))))
(defn hand-hm-get3-rec [n] (let [r (R. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-hm-get3 r :a nil)) acc (inc acc))) acc))))
(defn hand-kw-guard [n] (let [m {:a 1 :b 2 :c 3}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (if (vs.core/rt-kw? :b) (if (vs.core/rt-map? m) (< 1 (vs.core/rt-typed-kind m)) true) true) acc (inc acc))) acc))))
(defn mm-dispatch-only [n] (let [d (fn [x] (:kind x)) a {:kind :a}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (d a)) acc (inc acc))) acc))))
(defn mm-get-method [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (get-method mm :a)) acc (inc acc))) acc)))
(defn mm-nil [n] (let [a {:kind :a}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (mm a)) acc (inc acc))) acc))))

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
    (row "hand-hm-get3" n #(hand-hm-get3 n))
    (row "hand-hm-get3-rec" n #(hand-hm-get3-rec n))
    (row "hand-kw-guard" n #(hand-kw-guard n))
    (row "mm-dispatch-only" n #(mm-dispatch-only n))
    (row "mm-get-method" n #(mm-get-method n))
    (row "mm-nil" n #(mm-nil n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
