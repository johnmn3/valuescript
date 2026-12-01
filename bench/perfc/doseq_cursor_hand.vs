;; hand_doseq.vs — perf-C (2026-12-01): the hand gate of doseq's cursor walk, as a program on the shipped pair before the
;; build. Today (doseq [x coll] body) is (loop [s (seq coll)] (when s (let [x (first s)] body (recur (next s))))): a seq
;; cell an element. The cursor walk keeps TWO loop locals — the collection and an index — and reads a vector's element by
;; nth; any other collection walks its seq as before (index -1), in the same loop, the body written once. Nothing but
;; the loop's own local holds what is walked (the temp lives in the first binding's init alone).
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn dq-today [v] (let [a (atom [])] (doseq [x v] (swap! a conj x)) @a))
(defn dq-cur [v]
  (let [a (atom [])
        v0 v]
    (loop [c (let [c0 v0] (if (vs.core/rt-kvec? c0) (if (< 0 (count c0)) c0 nil) (seq c0)))
           i (if (vs.core/rt-kvec? c) 0 -1)
           n (if (< i 0) 0 (count c))]
      (when (not (nil? c))
        (let [x (if (< i 0) (first c) (nth c i))]
          (swap! a conj x)
          (recur (if (< i 0) (next c) (if (< (+ i 1) n) c nil)) (if (< i 0) -1 (+ i 1)) n))))
    @a))
;; the walk alone: the body adds into a long array's cell (no atom write)
(defn w-today [v] (let [a (long-array 1)] (doseq [x v] (aset a 0 (+ (aget a 0) (long x)))) (aget a 0)))
(defn w-cur [v]
  (let [a (long-array 1)
        v0 v]
    (loop [c (let [c0 v0] (if (vs.core/rt-kvec? c0) (if (< 0 (count c0)) c0 nil) (seq c0)))
           i (if (vs.core/rt-kvec? c) 0 -1)
           n (if (< i 0) 0 (count c))]
      (when (not (nil? c))
        (let [x (if (< i 0) (first c) (nth c i))]
          (aset a 0 (+ (aget a 0) (long x)))
          (recur (if (< i 0) (next c) (if (< (+ i 1) n) c nil)) (if (< i 0) -1 (+ i 1)) n))))
    (aget a 0)))
(defn s-today [v] (let [a (atom 0)] (doseq [x v] (swap! a + x)) @a))
(defn s-cur [v]
  (let [a (atom 0)
        v0 v]
    (loop [c (let [c0 v0] (if (vs.core/rt-kvec? c0) (if (< 0 (count c0)) c0 nil) (seq c0)))
           i (if (vs.core/rt-kvec? c) 0 -1)
           n (if (< i 0) 0 (count c))]
      (when (not (nil? c))
        (let [x (if (< i 0) (first c) (nth c i))]
          (swap! a + x)
          (recur (if (< i 0) (next c) (if (< (+ i 1) n) c nil)) (if (< i 0) -1 (+ i 1)) n))))
    @a))
(defn row [nm n g one]
  (loop [i 0] (if (< i 2) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))
        [_ a] (allocs one)]
    (println "ROW" nm "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n) "allocs/call" a)))
(defn rep1 [f a reps] (loop [i 0 x nil] (if (< i reps) (recur (inc i) (f a)) x)))
(let [srcs [["empty-vec" []] ["one" [7]] ["v33" (vec (range 33))] ["v1000" (vec (range 1000))]
            ["subvec" (subvec (vec (range 100)) 10 60)] ["nil" nil] ["list" (apply list (range 50))] ["range" (range 50)]
            ["lazy" (map inc (range 50))] ["map" {:a 1 :b 2 :c 3}] ["set" #{1 2 3}] ["string" "hello"]
            ["nested" [[1 2] [3 4] nil [5]]] ["mixed" [1 :k "s" nil 2.5 [3]]]]]
  (doseq [[nm v] srcs]
    (let [a (dq-today v) b (dq-cur v)]
      (println (if (= a b) "SAME " "WRONG") nm (count a) (if (= a b) "" (str a " / " b)))))
  (let [v (vec (range 1000)) v2 (vec (range 100000))]
    (println "CHECK" (w-today v) (w-cur v) (s-today v) (s-cur v) (w-today v2) (w-cur v2))
    (row "walk today 1,000" 20000 #(rep1 w-today v 20) #(w-today v))
    (row "walk cursor 1,000" 100000 #(rep1 w-cur v 100) #(w-cur v))
    (row "walk today 100,000" 100000 #(rep1 w-today v2 1) #(w-today v2))
    (row "walk cursor 100,000" 500000 #(rep1 w-cur v2 5) #(w-cur v2))
    (row "swap! today 1,000" 10000 #(rep1 s-today v 10) #(s-today v))
    (row "swap! cursor 1,000" 10000 #(rep1 s-cur v 10) #(s-cur v)))
  (println "DONE"))
