(ns probe-detail)

(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(defn- s30 [n] (reduce + 0 (range n)))
(defn- s40 [n] (transduce (comp (map inc) (take n)) + 0 (iterate inc 0)))
(defn- s41 [n] (reduce + 0 (take n (iterate inc 0))))

(defn- g-calls [n]
  (let [c (atom 0)]
    [(transduce (take n) + 0 (iterate (fn [x] (swap! c inc) (inc x)) 0)) @c]))
(defn- g-calls-chain [n]
  (let [c (atom 0)]
    [(reduce + 0 (take n (iterate (fn [x] (swap! c inc) (inc x)) 0))) @c]))
(defn- g-order []
  (let [log (atom [])]
    (transduce (comp (map (fn [x] (swap! log conj [:m x]) x)) (take 3))
               (completing (fn [a x] (swap! log conj [:f x]) (+ a x)))
               0
               (iterate (fn [x] (swap! log conj [:g x]) (inc x)) 0))
    @log))

;; a take transducer whose count is not positive: Clojure's reads one element (the stages before it run on it)
(defn- take0-lit [v] (let [c (atom 0)] [(transduce (comp (map (fn [x] (swap! c inc) x)) (take 0)) + 0 v) @c]))
(defn- take0-lit-nf [v] (let [c (atom 0)] (no-fuse [(transduce (comp (map (fn [x] (swap! c inc) x)) (take 0)) + 0 v) @c])))
(defn- take-n [n v] (let [c (atom 0)] [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 v) @c]))
(defn- take-n-nf [n v] (let [c (atom 0)] (no-fuse [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 v) @c])))
(defn- take-n-into [n v] (let [c (atom 0)] [(into [] (comp (map (fn [x] (swap! c inc) x)) (take n)) v) @c]))
(defn- take-n-into-nf [n v] (let [c (atom 0)] (no-fuse [(into [] (comp (map (fn [x] (swap! c inc) x)) (take n)) v) @c])))

(println "s30 1000" (allocs #(s30 1000)) "3000000" (allocs #(s30 3000000)))
(println "s41 5" (allocs #(s41 5)) "50" (allocs #(s41 50)))
(println "s40 5" (allocs #(s40 5)) "50" (allocs #(s40 50)))
(println "g-calls" (g-calls 0) (g-calls 1) (g-calls 3))
(println "g-calls-chain" (g-calls-chain 1) (g-calls-chain 3))
(println "g-order" (g-order))
(println "take0-lit" (take0-lit [1 2 3]) "no-fuse" (take0-lit-nf [1 2 3]))
(println "take-n 0" (take-n 0 [1 2 3]) "no-fuse" (take-n-nf 0 [1 2 3]))
(println "take-n -1" (take-n -1 [1 2 3]) "no-fuse" (take-n-nf -1 [1 2 3]))
(println "take-n 2" (take-n 2 [1 2 3]) "no-fuse" (take-n-nf 2 [1 2 3]))
(println "take-n-into 0" (take-n-into 0 [1 2 3]) "no-fuse" (take-n-into-nf 0 [1 2 3]))
