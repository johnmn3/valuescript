(ns c11.mapcat-rows)
;; C11 probe: mapcat's inner walk, attributed. args: <n> <runs>.
;; ROW name answer med min max (ns an input element) allocs/el, then CLS lines: class blockSize allocs/el.

(defn f [x] (+ x 3))
(defn g [x] [x (inc x)])

(defn r-mapcat [n] (reduce + 0 (map f (mapcat (fn [x] [x (inc x)]) (range n)))))
(defn r-mapcat-filter [n] (reduce + 0 (filter even? (mapcat (fn [x] [x (inc x)]) (range n)))))
(defn r-mapcat-g [n] (reduce + 0 (mapcat g (range n))))
(defn r-hand [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (f i) (f (inc i)))) a)))
;; the pieces of the inner walk, by hand
(defn r-lit [n] (loop [i 0 a 0] (if (< i n) (let [v [i (inc i)]] (recur (inc i) (+ a (count v)))) a)))
(defn r-call-g [n] (loop [i 0 a 0] (if (< i n) (let [v (g i)] (recur (inc i) (+ a (count v)))) a)))
(defn r-seq [n] (loop [i 0 a 0] (if (< i n) (let [s (seq [i (inc i)])] (recur (inc i) (if s (+ a 1) a))) a)))
(defn r-walk [n]
  (loop [i 0 a 0]
    (if (< i n)
      (recur (inc i) (loop [ys (seq [i (inc i)]) a2 a] (if ys (let [y (first ys)] (recur (next ys) (+ a2 (f y)))) a2)))
      a)))
(defn r-walk-idx [n]
  (loop [i 0 a 0]
    (if (< i n)
      (recur (inc i) (let [v [i (inc i)] c (count v)] (loop [j 0 a2 a] (if (< j c) (recur (inc j) (+ a2 (f (nth v j)))) a2))))
      a)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm n runs g]
  (let [ts (loop [i 0 acc []]
             (if (< i runs)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        _ (vs.core/start-alloc-tracking)
        r (g)
        rows (vs.core/stop-alloc-tracking)
        allocs (reduce + (map :allocs rows))
        per (fn [t] (/ (double t) n))]
    (println "ROW" nm (pr-str r) "med" (per (med ts)) "min" (per (apply min ts)) "max" (per (apply max ts))
             "allocs/el" (/ (double allocs) n))
    (doseq [m rows] (when (pos? (:allocs m)) (println "  CLS" (:cls m) (:blockSize m) (/ (double (:allocs m)) n))))))

(let [n (parse-long (first *command-line-args*))
      runs (parse-long (second *command-line-args*))
      only (nth *command-line-args* 2 nil)
      rs [["mapcat-map-sum" r-mapcat] ["mapcat-filter" r-mapcat-filter] ["mapcat-g-sum" r-mapcat-g] ["hand" r-hand]
          ["lit" r-lit] ["call-g" r-call-g] ["seq-lit" r-seq] ["walk-seq" r-walk] ["walk-idx" r-walk-idx]]]
  (doseq [[nm h] rs] (when (or (nil? only) (= only nm)) (row nm n runs #(h n))))
  (println "DONE"))
