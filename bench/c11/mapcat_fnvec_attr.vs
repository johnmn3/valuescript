(ns c11.mapcat-fnvec-attr)
;; C11 follow-on probe: where mapcat-g's 5.68 allocs an input element go. g is a named fn returning a fresh vector.
;; Each row adds one form; the difference of two rows is that form's allocs an input element. args: <n> <runs>.
(defn g [x] [x (inc x)])
(defn h [x] (+ x 0))
(defn a0 [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a i)) a)))
(defn a1 [n] (loop [i 0 a 0] (if (< i n) (let [c (h i)] (recur (inc i) (+ a c))) a)))
(defn a2 [n] (loop [i 0 a 0] (if (< i n) (let [c (g i)] (recur (inc i) (if c (+ a i) a))) a)))
(defn a3 [n] (loop [i 0 a 0] (if (< i n) (let [c (g i)] (recur (inc i) (if (vector? c) (+ a (count c)) a))) a)))
(defn a4 [n] (loop [i 0 a 0] (if (< i n) (let [c (g i)] (recur (inc i) (if (vector? c) (+ a (nth c 0)) a))) a)))
(defn a5 [n] (loop [i 0 a 0] (if (< i n) (let [c (g i)] (recur (inc i) (if (vector? c) (+ a (nth c 0) (nth c 1)) a))) a)))
(defn a6 [n] (loop [i 0 a 0]
               (if (< i n)
                 (let [c (g i)]
                   (recur (inc i) (if (vector? c) (let [k (count c)] (loop [j 0 b a] (if (< j k) (recur (inc j) (+ b (nth c j))) b))) a)))
                 a)))
(defn l2 [n] (loop [i 0 a 0] (if (< i n) (let [c [i (inc i)]] (recur (inc i) (if c (+ a i) a))) a)))
(defn l5 [n] (loop [i 0 a 0] (if (< i n) (let [c [i (inc i)]] (recur (inc i) (+ a (nth c 0) (nth c 1)))) a)))
;; what a see-through of g would emit: g's body with x bound, its vector's elements bound in order, no vector
(defn s0 [n] (loop [i 0 a 0] (if (< i n) (let [x i y0 x y1 (inc x)] (recur (inc i) (+ (+ a y0) y1))) a)))
(defn row-g [n] (reduce + 0 (mapcat g (range n))))
(defn row-lit [n] (reduce + 0 (mapcat (fn [x] [x (inc x)]) (range n))))
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n runs f]
  (let [ts (loop [i 0 acc []] (if (< i runs) (let [t0 (System/nanoTime) _ (f) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        _ (vs.core/start-alloc-tracking) r (f) rows (vs.core/stop-alloc-tracking)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "allocs/el" (/ (double (reduce + (map :allocs rows))) n))
    (doseq [m rows] (when (pos? (:allocs m)) (println "  CLS" (:cls m) (:blockSize m) (/ (double (:allocs m)) n))))))
(let [n (parse-long (first *command-line-args*)) runs (parse-long (second *command-line-args*))]
  (doseq [[nm f] [["a0-loop" a0] ["a1-call-h" a1] ["a2-call-g" a2] ["a3-vector?+count" a3] ["a4-nth0" a4] ["a5-nth0+1" a5]
                  ["a6-idx-walk" a6] ["l2-lit" l2] ["l5-lit-nth" l5] ["s0-see-through" s0] ["row-g" row-g] ["row-lit" row-lit]]]
    (row nm n runs #(f n)))
  (println "DONE"))
