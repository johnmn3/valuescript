;; L24 S1 P1 (R1 b): I-1 inside a UNIT opened by hand in a form that keeps running — the kernel's allocation counters
;; over the unit's life (rt-alloc-track-start/stop: words 0..15 allocs by class, 16..31 frees). Expected: left = a small
;; constant (the counters block itself + the unit's INT32 handle box), the same on every repeat; pages flat.
(ns l24-p1)
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(defn sums [s]
  (loop [i 0 a 0 f 0]
    (if (< i 16) (recur (inc i) (+ a (vs.core/rt-kstat-at s i)) (+ f (vs.core/rt-kstat-at s (+ 16 i)))) [a f])))
(defn probe [n]
  (vs.core/rt-alloc-track-start)
  (let [m (vs.core/rt-unit-begin)
        c (count (build n))]
    (vs.core/rt-unit-end m)
    (let [s (vs.core/rt-alloc-track-stop)
          af (sums s)]
      (println (str "P1 n=" n " count=" c " allocated=" (nth af 0) " freed=" (nth af 1) " left=" (- (nth af 0) (nth af 1)) " pages=" (vs.core/rt-memory-pages)))
      (vs.core/rt-kstat-free s))))
(probe 100)
(probe 2000)
(probe 2000)
(probe 2000)
(probe 2000)
