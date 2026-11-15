;; L09 C14, audit M3: what `prog-h-aset-coerce` (core.vs: the kind test + `prog-h-arr-coerce` call that `aset` makes on every store of a
;; primitive array) costs ALONE, so the number is not read off two noisy whole-`aset` loops on boxes at load 14. Three rows, N each,
;; the same loop shape (an index loop calling one function):
;;   baseline       (aget a j)                              -- the loop + one core call that does no coerce
;;   coerce-int     (vs.core/prog-h-aset-coerce a i)        -- an int-array: kind 1..8, so prog-h-arr-coerce runs
;;   coerce-object  (vs.core/prog-h-aset-coerce a i)        -- an Object array: the kind test only
;; Needs a builder that carries core.vs's row (a member link / a cut); the committed builder has no `vs.core/prog-h-aset-coerce`.
;;
;;   vs run vs/bench/core-census/aset_coerce_cost.vs       (prints: label N ms ns/op, three reps per row)
(ns aset-coerce-cost)

(defn timed [label n f]
  (let [t0 (System/nanoTime)
        _ (f)
        ms (/ (- (System/nanoTime) t0) 1000000.0)]
    (println label n ms (/ (* ms 1000000.0) n))))

(defn base [a n] (loop [i 0] (when (< i n) (aget a (rem i 1000)) (recur (inc i)))))
(defn coerce [a n] (loop [i 0] (when (< i n) (vs.core/prog-h-aset-coerce a i) (recur (inc i)))))

(let [n 2000000
      ia (int-array 1000)
      oa (make-array 1000)]
  (dotimes [r 3]
    (timed "baseline-aget" n (fn [] (base ia n)))
    (timed "coerce-int-array" n (fn [] (coerce ia n)))
    (timed "coerce-object-array" n (fn [] (coerce oa n)))))
