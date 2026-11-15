;; L24 S1 P5 (R6's basis, K4): the cost of a unit opened and tossed by hand, as the lowering would pay it per form today:
;; rt-unit-begin (the scope open: a class-5 atom block, a class-14 keep block, a class-14 log chunk, an INT32 handle box)
;; + rt-unit-end (the toss + flush). 100,000 pairs, ms; and the allocation counters over 1,000 pairs.
(ns l24-p5)
(defn sums [s]
  (loop [i 0 a 0 f 0]
    (if (< i 16) (recur (inc i) (+ a (vs.core/rt-kstat-at s i)) (+ f (vs.core/rt-kstat-at s (+ 16 i)))) [a f])))
(let [t0 (System/currentTimeMillis)]
  (loop [i 0] (when (< i 100000) (recur (inc i))))
  (println (str "P5 empty loop 100000 ms=" (- (System/currentTimeMillis) t0))))
(let [t0 (System/currentTimeMillis)]
  (loop [i 0] (when (< i 100000) (let [m (vs.core/rt-unit-begin)] (vs.core/rt-unit-end m)) (recur (inc i))))
  (println (str "P5 unit open+toss 100000 ms=" (- (System/currentTimeMillis) t0))))
(let [t0 (System/currentTimeMillis)]
  (loop [i 0] (when (< i 100000) (let [v [i (inc i)]] (count v)) (recur (inc i))))   ;; S2: the let's own scope (S1 hand-opened a unit around the vector; a unit tossed inside the let frees what it bound)
  (println (str "P5 unit around a 2-vector 100000 ms=" (- (System/currentTimeMillis) t0))))
(vs.core/rt-alloc-track-start)
(loop [i 0] (when (< i 1000) (let [m (vs.core/rt-unit-begin)] (vs.core/rt-unit-end m)) (recur (inc i))))
(let [s (vs.core/rt-alloc-track-stop) af (sums s)]
  (println (str "P5 1000 pairs: allocated=" (nth af 0) " freed=" (nth af 1) " per-pair allocs=" (/ (nth af 0) 1000.0)))
  (loop [c 0] (when (< c 16) (let [n (vs.core/rt-kstat-at s c)] (when (> n 0) (println (str "P5   class " c " allocs " n " frees " (vs.core/rt-kstat-at s (+ 16 c)))))) (recur (inc c))))
  (vs.core/rt-kstat-free s))
(println (str "P5 pages " (vs.core/rt-memory-pages)))
