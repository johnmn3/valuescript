(ns c11.mapcat-attr)
;; C11 re-derivation probe: the inner walk of F1's mapcat arm (macros.vs -f1-body "mapcat") built up one form at a
;; time over i in [0, n). Each row adds one form to the row before it; the difference of two rows is that form's
;; allocations an input element. args: <n>. ROW name answer allocs/el, then CLS class blockSize allocs/el.
(defn f [x] (+ x 3))
(defn r0 [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a i)) a)))
(defn r1 [n] (loop [i 0 a 0] (if (< i n) (let [v [i (inc i)]] (recur (inc i) (if v (+ a i) a))) a)))
(defn r2 [n] (loop [i 0 a 0] (if (< i n) (let [v [i (inc i)] s (seq v)] (recur (inc i) (if s (+ a i) a))) a)))
(defn r3 [n] (loop [i 0 a 0] (if (< i n) (let [v [i (inc i)] s (seq v) y0 (first s)] (recur (inc i) (+ a y0))) a)))
(defn r4 [n] (loop [i 0 a 0] (if (< i n) (let [v [i (inc i)] s (seq v) y0 (first s) s1 (next s)] (recur (inc i) (if s1 (+ a y0) a))) a)))
(defn r5 [n] (loop [i 0 a 0] (if (< i n) (let [v [i (inc i)] s (seq v) y0 (first s) s1 (next s) y1 (first s1)] (recur (inc i) (+ a y0 y1))) a)))
(defn r6 [n] (loop [i 0 a 0] (if (< i n) (let [v [i (inc i)] s (seq v) y0 (first s) s1 (next s) y1 (first s1) s2 (next s1)] (recur (inc i) (if s2 a (+ a y0 y1)))) a)))
(defn r7 [n] (loop [i 0 a 0] (if (< i n) (let [v [i (inc i)] s (seq v) y0 (first s) s1 (next s) y1 (first s1) s2 (next s1)] (recur (inc i) (if s2 a (+ a (f y0) (f y1))))) a)))
(defn r8 [n]
  (loop [i 0 a 0]
    (if (< i n)
      (recur (inc i) (loop [ys (seq [i (inc i)]) a2 a] (if ys (let [y (first ys)] (recur (next ys) (+ a2 (f y)))) a2)))
      a)))
(defn r9 [n] (reduce + 0 (map f (mapcat (fn [x] [x (inc x)]) (range n)))))
(defn row [nm n g]
  (g)
  (let [_ (vs.core/start-alloc-tracking) r (g) rows (vs.core/stop-alloc-tracking)]
    (println "ROW" nm (pr-str r) "allocs/el" (/ (double (reduce + (map :allocs rows))) n))
    (doseq [m rows] (when (pos? (:allocs m)) (println "  CLS" (:cls m) (:blockSize m) (/ (double (:allocs m)) n))))))
(let [n (parse-long (first *command-line-args*))]
  (doseq [[nm h] [["r0-loop" r0] ["r1-vec" r1] ["r2-seq" r2] ["r3-first" r3] ["r4-next" r4] ["r5-first2" r5]
                  ["r6-next2" r6] ["r7-f" r7] ["r8-walk" r8] ["r9-row" r9]]]
    (row nm n #(h n)))
  (println "DONE"))
