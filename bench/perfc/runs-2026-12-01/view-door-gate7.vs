;; gate7: what the three pins that still fail on pair 0b715d18 are made of. Allocation counts, one thread.
(defrecord R [a b])
(defn mk [i] (R. i 2))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
;; the boxing question: the same loops below and above a 65,536 sum
(defn sum-vec [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r [i 2]] (+ acc (+ (nth r 0) (nth r 1))))) acc)))
(defn sum-let [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r {:a i :b 2}] (+ acc (+ (:a r) (:b r))))) acc)))
(defn sum-mk-let [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r (mk i)] (+ acc (+ (:a r) (:b r))))) acc)))
(defn sum-plain [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (+ i 2))) acc)))
(defn sum-vec-1 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r [i 2]] (+ acc (nth r 0)))) acc)))
(defn sum-let-get [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r {:a i :b 2}] (+ acc (get r :a)))) acc)))
;; the keyword-stage question
(defn xf-kw [n] (transduce (comp (map mk) (map :a)) + 0 (range n)))
(defn xf-fn [n] (transduce (comp (map mk) (map (fn [r] (:a r)))) + 0 (range n)))
(defn xf-kw-only [n] (transduce (comp (map (fn [i] (R. i 2))) (map :a)) + 0 (range n)))
(defn xf-mapkw [n] (transduce (comp (map (fn [i] {:a i})) (map :a)) + 0 (range n)))
(doseq [[nm f] [["sum-plain" sum-plain] ["sum-vec" sum-vec] ["sum-vec-1" sum-vec-1] ["sum-let" sum-let]
                ["sum-let-get" sum-let-get] ["sum-mk-let" sum-mk-let]
                ["xf-kw" xf-kw] ["xf-fn" xf-fn] ["xf-kw-only" xf-kw-only] ["xf-mapkw" xf-mapkw]]]
  (doseq [n [300 1000]]
    (let [[r a] (allocs #(f n))]
      (println "GATE7" nm "n" n "=>" r "allocs" a))))
