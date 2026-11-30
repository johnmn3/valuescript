;; p1_maplit_gate — Perf-C wave 8, THE MAP LITERAL, the hand gate (no build): a literal is built by rt-kvmap-own as a
;; chain of PERSISTENT assocs from the empty map, each intermediate root path-copied, sealed and retired. The hand shape
;; builds the same map once through the kernel's transient path (assoc! under the defer flag, one seal at persistent!).
;; Both read by nil? through a let (no count: the base's zero-heap regression on a counted literal).
;;   VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 … /home/user/bin/probe bin/vs run bench/perfc/p1_maplit_gate.clj 100000
(ns perfc.p1-maplit-gate)

(defn lit2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m {:a i :b i}] (if (nil? m) acc (inc acc)))) acc)))
(defn tr2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m (persistent! (assoc! (assoc! (transient {}) :a i) :b i))] (if (nil? m) acc (inc acc)))) acc)))
(defn lit3 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m {:vs-t "x" :a i :b 2}] (if (nil? m) acc (inc acc)))) acc)))
(defn tr3 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m (persistent! (assoc! (assoc! (assoc! (transient {}) :vs-t "x") :a i) :b 2))] (if (nil? m) acc (inc acc)))) acc)))
(defn lit8 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m {:a i :b i :c i :d i :e i :f i :g i :h i}] (if (nil? m) acc (inc acc)))) acc)))
(defn tr8 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m (persistent! (-> (transient {}) (assoc! :a i) (assoc! :b i) (assoc! :c i) (assoc! :d i) (assoc! :e i) (assoc! :f i) (assoc! :g i) (assoc! :h i)))] (if (nil? m) acc (inc acc)))) acc)))
(defn same? [] [(= {:a 1 :b 1} (persistent! (assoc! (assoc! (transient {}) :a 1) :b 1)))
                (= (hash {:a 1 :b 1}) (hash (persistent! (assoc! (assoc! (transient {}) :a 1) :b 1))))
                (= (keys {:a 1 :b 2 :c 3}) (keys (persistent! (assoc! (assoc! (assoc! (transient {}) :a 1) :b 2) :c 3))))])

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
    (println "SAME" (same?))
    (row "lit2" n #(lit2 n))
    (row "tr2" n #(tr2 n))
    (row "lit3" n #(lit3 n))
    (row "tr3" n #(tr3 n))
    (row "lit8" n #(lit8 n))
    (row "tr8" n #(tr8 n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
