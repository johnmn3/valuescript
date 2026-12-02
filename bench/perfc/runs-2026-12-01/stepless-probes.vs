(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn r2 [n] (reduce (fn [acc i] (+ acc i)) 0 (range n)))
(defn r6 [n] (reduce (fn [acc i] (+ acc i)) 0 (map inc (range n))))
(defn r4 [v] (reduce (fn [acc x] (+ acc x)) 0 v))
(def v (vec (range 1000)))
(doseq [[nm f] [["r2" #(r2 1000)] ["r6" #(r6 1000)] ["r4" #(r4 v)]]]
  (let [[r a] (allocs f)] (println "F6PROBE" nm r "allocs" a)))
;; ----- beta.vs
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn s-plus [n] (reduce (fn [acc i] (+ acc i)) 0 (map inc (range n))))
(defn s-mul [n] (reduce (fn [acc i] (+ acc (* i 2))) 0 (map inc (range n))))
(defn s-odd [n] (reduce (fn [acc x] (if (odd? x) (+ acc x) acc)) 0 (map inc (range n))))
(defn z-plus [n] (reduce (fn [acc i] (+ acc i)) 0 (range n)))
(defn z-mul [n] (reduce (fn [acc i] (+ acc (* i 2))) 0 (range n)))
(doseq [[nm f] [["staged +" #(s-plus 1000)] ["staged (+ acc (* i 2))" #(s-mul 1000)] ["staged odd" #(s-odd 1000)]
                ["stepless +" #(z-plus 1000)] ["stepless (+ acc (* i 2))" #(z-mul 1000)]]]
  (let [[r a] (allocs f)] (println "BETA" nm r "allocs" a)))
;; ----- parts.vs
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(println "PARTS" (some? (vs.core/rt-range-parts (range 1000))) (vs.core/rt-indexed? (vec (range 10))) (vs.core/rt-indexed? (range 10)))
;; the arm by hand: a loop over the range's indexes with the reducing fn's body in place
(defn hand [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [acc acc i i] (+ acc i))) acc)))
(defn hand2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) ((fn [acc i] (+ acc i)) acc i)) acc)))
(doseq [[nm f] [["hand-let" #(hand 1000)] ["hand-fn" #(hand2 1000)]]]
  (let [[r a] (allocs f)] (println "PARTS" nm r "allocs" a)))
