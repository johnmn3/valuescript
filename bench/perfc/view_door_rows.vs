;; THE VIEW THROUGH A LET AND ACROSS A CALL — the rows as a program writes them (perf-C, 2026-12-01). ns and allocations a
;; unit, median of 5. program_runtime.vs dvw_* (THE DROP, THE RECORD, THE RENAME); test/vs/view_door_test.vs holds answers.
(defrecord R [a b])
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g] (vs.core/start-alloc-tracking) (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn mk [i] (R. i 2))
(defn mkm [i] {:a i :b 2})
;; the bars: the constructor spelled in the frame (perfc/view-type), two plain stages
(defn bar-frame [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a (R. i 2)))) acc)))
(defn bar-xf [n] (transduce (comp (map inc) (map inc)) + 0 (range n)))
;; a let-bound literal read by key
(defn let-map [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r {:a i :b 2}] (+ acc (+ (:a r) (:b r))))) acc)))
(defn let-vec [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r [i 2]] (+ acc (+ (nth r 0) (nth r 1))))) acc)))
(defn let-keys [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [{:keys [a b]} (mkm i)] (+ acc (+ a b)))) acc)))
;; a record made by a small defn
(defn rec-fn [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a (mk i)))) acc)))
(defn rec-fn-let [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r (mk i)] (+ acc (+ (:a r) (:b r))))) acc)))
;; stages of a fused run
(defn xf-rec [n] (transduce (comp (map mk) (map :a)) + 0 (range n)))
(defn xf-rec-fns [n] (transduce (comp (map (fn [i] (R. i 2))) (map (fn [r] (:a r)))) + 0 (range n)))
(defn xf-rec-3 [n] (transduce (comp (map mk) (filter (fn [r] (even? (:b r)))) (map (fn [r] (+ (:a r) (:b r))))) + 0 (range n)))
(defn xf-map [n] (transduce (comp (map mkm) (map :a)) + 0 (range n)))
(defn red-seq [n] (reduce + 0 (map :a (map mk (range n)))))
(defn red-fn [n] (reduce (fn [acc i] (+ acc (:a (mk i)))) 0 (range n)))
;; not this unit: a record that leaves its stage (built, as it must be)
(defn xf-into [n] (count (into [] (map mk) (range n))))
(defn row [nm n g]
  (g) (g)
  (let [ts (loop [i 0 acc []] (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [r a] (allocs g)]
    (println "ROW" nm "ns" (/ (double (med ts)) n) "allocs" (/ (double a) n) "=" r)))
(let [n 20000]
  (row "bar: (:a (R. i 2)), the constructor in the frame" n #(bar-frame n))
  (row "bar: transduce (map inc) (map inc)" n #(bar-xf n))
  (row "let-bound map read by key" n #(let-map n))
  (row "let-bound vector read by index" n #(let-vec n))
  (row "let {:keys [a b]} of a small defn's map (not this unit)" n #(let-keys n))
  (row "(:a (mk i)), mk a small defn of (R. i 2)" n #(rec-fn n))
  (row "(let [r (mk i)] (+ (:a r) (:b r)))" n #(rec-fn-let n))
  (row "transduce (map mk) (map :a)" n #(xf-rec n))
  (row "transduce (map (fn [i] (R. i 2))) (map (fn [r] (:a r)))" n #(xf-rec-fns n))
  (row "transduce (map mk) (filter (fn …)) (map (fn …))" n #(xf-rec-3 n))
  (row "transduce (map mkm) (map :a)" n #(xf-map n))
  (row "reduce + 0 (map :a (map mk (range n)))" n #(red-seq n))
  (row "reduce (fn [acc i] (+ acc (:a (mk i)))) (not fused today)" n #(red-fn n))
  (row "into [] (map mk): the record leaves, so it is built" n #(xf-into n)))
(println "DONE")
