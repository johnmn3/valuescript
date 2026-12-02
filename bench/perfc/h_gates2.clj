;; h_gates2 — bench seat, perf research: the hand gates that use forms a build may not serve (transients, `methods`,
;; vreset!, a core fn read as a value). Kept apart from h_gates.clj so one unserved form cannot stop the rest.
;;   VS:   bin/vs run bench/perfc/h_gates2.clj 100000
;;   JVM:  clojure -M -i bench/perfc/h_gates2.clj -e '(perfc.h-gates2/-main "1000000")'
(ns perfc.h-gates2)

(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [x] 1)
(defmethod mm :b [x] 2)

;; the rows (copies of prim_rows.clj's)
(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))
(defn vec-assoc [n v] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn atom-swap [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))

;; lever multimethod-exact-path: the dispatch by hand — the method table read once, the key read, the method called
(defn mm-by-hand [n] (let [a {:kind :a} b {:kind :b} ms (methods mm)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [x (if (even? i) a b)] (+ acc ((get ms (:kind x)) x)))) acc))))
;; lever vec-assoc-in-place: the same updates through a transient (the writer the only holder)
(defn vec-assoc-transient [n v] (loop [i 0 t (transient v)] (if (< i n) (recur (inc i) (assoc! t (rem i 1000) i)) (count (persistent! t)))))
;; lever vswap-plain-write: a volatile read, add, written once
(defn vol-reset [n] (let [a (volatile! 0)] (loop [i 0] (if (< i n) (do (vreset! a (+ @a i)) (recur (inc i))) @a))))
;; lever swap-known-arith-entry: swap! with a fn literal in place of the core fn + read by name
(defn atom-swap-fn [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a (fn [x] (+ x i))) (recur (inc i))) @a))))
;; lever global-fn-value-read: a core fn read as a value each iteration, nothing called
(defn fnval-read [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? + nil) acc (inc acc))) acc)))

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
        v (vec (range 1000))]
    (row "multimethod-call" n #(multimethod-call n))
    (row "mm-by-hand" n #(mm-by-hand n))
    (row "atom-swap" n #(atom-swap n))
    (row "atom-swap-fn" n #(atom-swap-fn n))
    (row "vol-reset" n #(vol-reset n))
    (row "fnval-read" n #(fnval-read n))
    (row "vec-assoc" n #(vec-assoc n v))
    (row "vec-assoc-transient" n #(vec-assoc-transient n v))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
