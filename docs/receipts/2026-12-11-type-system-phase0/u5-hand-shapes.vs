(ns shapes)
;; The loops unit 5's step 3 emits for a (range …) / (iterate g x) written in the site, by hand, beside the sites as
;; written (today's lowering). Allocation counts and times on the shipped pair.
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn ms [g] (let [t0 (System/nanoTime) r (g)] [r (quot (- (System/nanoTime) t0) 1000000)]))

;; ── as written (today) ──
(defn e-take-xf [n] (transduce (comp (map inc) (take 5)) + 0 (range n)))
(defn e-take-chain [n] (reduce + 0 (take 5 (map inc (range n)))))
(defn e-take-while [n] (reduce + 0 (take-while #(< % 10) (map inc (range n)))))
(defn e-first [n] (first (filter #(> % 1000) (map inc (range n)))))
(defn e-some [n] (some #(when (> % 10) %) (map inc (range n))))
(defn e-reduced [n] (reduce (fn [a x] (if (> x 40) (reduced a) (+ a x))) 0 (map inc (range n))))
(defn e-iterate [n] (transduce (comp (map inc) (take n)) + 0 (iterate inc 0)))
(defn w-sum [n] (reduce + 0 (filter even? (map inc (range n)))))
(defn w-reduce-range [n] (reduce + 0 (range n)))
(defn w-iter-xf [n] (transduce (take n) + 0 (iterate inc 0)))
(defn w-iter-lazy [n] (reduce + 0 (take n (iterate inc 0))))

;; ── the range arm: (if (int? re) (let [en (long re)] (loop [i 0 acc INIT st 0] …)) SLOW) ──
(defn h-take-xf [n]
  (let [re n]
    (if (clojure.core/int? re)
      (let [en (long re)]
        (loop [i 0 acc 0 st 0]
          (if (< i en)
            (if (< st 5) (let [y (inc i)] (recur (inc i) (+ acc y) (inc st))) acc)
            acc)))
      -1)))
(defn h-take-while [n]
  (let [re n]
    (if (clojure.core/int? re)
      (let [en (long re)]
        (loop [i 0 acc 0]
          (if (< i en)
            (let [y (inc i)] (if (let [p y] (< p 10)) (recur (inc i) (+ acc y)) acc))
            acc)))
      -1)))
(defn h-first [n]
  (let [re n]
    (if (clojure.core/int? re)
      (let [en (long re)]
        (loop [i 0 acc nil]
          (if (< i en)
            (let [y (inc i)]
              (if (let [p y] (> p 1000))
                (let [a (let [a0 acc x y] (clojure.core/reduced x))]
                  (if (clojure.core/reduced? a) (clojure.core/unreduced a) (recur (inc i) a)))
                (recur (inc i) acc)))
            acc)))
      -1)))
(defn h-reduced [n]
  (let [re n]
    (if (clojure.core/int? re)
      (let [en (long re)]
        (loop [i 0 acc 0]
          (if (< i en)
            (let [y (inc i)]
              (let [a (let [a0 acc x y] (if (> x 40) (reduced a0) (+ a0 x)))]
                (if (clojure.core/reduced? a) (clojure.core/unreduced a) (recur (inc i) a))))
            acc)))
      -1)))
(defn h-sum [n]
  (let [re n]
    (if (clojure.core/int? re)
      (let [en (long re)]
        (loop [i 0 acc 0]
          (if (< i en)
            (let [y (inc i)] (if (even? y) (recur (inc i) (+ acc y)) (recur (inc i) acc)))
            acc)))
      -1)))
(defn h-reduce-range [n]
  (let [re n]
    (if (clojure.core/int? re)
      (let [en (long re)]
        (loop [i 0 acc 0] (if (< i en) (recur (inc i) (+ acc i)) acc)))
      -1)))
;; ── the gen arm: (loop [xp X0 acc INIT st 0 go 0] (if (< st n) (let [x (if (= go 0) xp (G xp))] … (recur x acc' st' 1)) acc)) ──
(defn h-iterate [n]
  (let [tn n]
    (loop [xp 0 acc 0 st 0 go 0]
      (if (< st tn)
        (let [x (if (= go 0) xp (inc xp))]
          (let [y (inc x)] (recur x (+ acc y) (inc st) 1)))
        acc))))
(defn h-iter-xf [n]
  (let [tn n]
    (loop [xp 0 acc 0 st 0 go 0]
      (if (< st tn)
        (let [x (if (= go 0) xp (inc xp))] (recur x (+ acc x) (inc st) 1))
        acc))))
;; the same with the bound read in place (a parameter), THE BOUND IN PLACE
(defn h-iter-xf-inplace [n]
  (loop [xp 0 acc 0 st 0 go 0]
    (if (< st n)
      (let [x (if (= go 0) xp (inc xp))] (recur x (+ acc x) (inc st) 1))
      acc)))

(defn row2 [nm p a b]
  (let [[r1 a1] (allocs #(p a)) [r2 a2] (allocs #(p b))]
    (println "ROW" nm "r" r1 r2 "allocs" a1 a2)))
(defn rowt [nm p n]
  (let [[r t] (ms #(p n)) [_ a] (allocs #(p n))]
    (println "ROWT" nm "n" n "r" r "ms" t "allocs" a)))

(println "CORES" (vs.core/prog--available-processors--0))
(row2 "e-take-xf" e-take-xf 10000 100000000)
(row2 "h-take-xf" h-take-xf 10000 100000000)
(row2 "e-take-chain" e-take-chain 10000 100000000)
(row2 "e-take-while" e-take-while 10000 100000000)
(row2 "h-take-while" h-take-while 10000 100000000)
(row2 "h-first" h-first 10000 100000000)
(row2 "h-reduced" h-reduced 10000 100000000)
(row2 "e-reduced" e-reduced 10000 100000000)
(row2 "e-iterate" e-iterate 5 50)
(row2 "h-iterate" h-iterate 5 50)
(rowt "e-first" e-first 10000)
(rowt "e-some" e-some 10000)
(rowt "e-first" e-first 10000000)
(rowt "e-some" e-some 10000000)
(rowt "h-first" h-first 10000000)
(rowt "w-sum" w-sum 1000000)
(rowt "h-sum" h-sum 1000000)
(rowt "w-sum" w-sum 4000)
(rowt "h-sum" h-sum 4000)
(rowt "w-reduce-range" w-reduce-range 1000000)
(rowt "h-reduce-range" h-reduce-range 1000000)
(rowt "w-iter-xf" w-iter-xf 1000000)
(rowt "h-iter-xf" h-iter-xf 1000000)
(rowt "h-iter-xf-inplace" h-iter-xf-inplace 1000000)
(rowt "w-iter-lazy" w-iter-lazy 100000)
(rowt "h-iterate" h-iterate 1000000)
