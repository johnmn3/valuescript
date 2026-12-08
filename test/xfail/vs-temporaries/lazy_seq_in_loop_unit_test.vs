;; gaps: TMP-M16 · constraints: L21 §9 M16
(ns lazy-seq-in-loop-unit-test
  "A lazy seq over a vector, made inside a unit, is reclaimed at the unit's end — red-first
   (§9 M16).

   MEASURED 2026-10-26, 1,000 runs each in a unit of its own (vs.core/rt-unit-begin / rt-unit-end, as vs.http.server
   cuts a request), the census's class 7 (576-byte blocks) after against before:
     a unit that does nothing (the control)                 +17
     `(first (keep f [1 2]))`                               +2,017
     the same inside a loop, vs.host's await shape          +2,017
   (scratchpad a1/pin_numbers.vs under `vs`). On the Durable Object host (workerd, the a1_probe5 routes) the loop's
   +2 a run showed and the bare keep's did not; here both do, so the leak is the lazy seq's, wherever the unit is.
   vs.host no longer makes the shape (its loops test counts and scan by reduce, f2623b1cb); this pin is the kernel's."
  (:require [clojure.test :refer [deftest is]]))

(defn- class-used [c] (:usedBlocks (nth (vs.core/get-slab-census) c)))

(defn- in-unit [f]
  (let [m (vs.core/rt-unit-begin)]
    (try (f) (finally (vs.core/rt-unit-end m)))
    nil))

(defn- nothing [] 1)

(defn- keep-alone [] (first (keep (fn [r] (when (= r 1) [r r])) [1 2])))

(defn- keep-in-loop []
  (loop [i 0]
    (let [x (first (keep (fn [r] (when (= r i) [r r])) [1 2]))]
      (if x x (recur (inc i))))))

(defn- moved-by [f n]
  (dotimes [_ 50] (in-unit f))          ;; warm: a class's first page, the caches
  (let [a (class-used 7)]
    (dotimes [_ n] (in-unit f))
    (- (class-used 7) a)))

(deftest the-control-keeps-next-to-nothing
  (is (<= (moved-by nothing 1000) 40) "a unit that allocates nothing of its own: +17 measured"))

(deftest a-lazy-seq-goes-with-its-unit
  (is (<= (moved-by keep-alone 1000) 40) "(first (keep …)) in a unit: +2,017 measured")
  (is (<= (moved-by keep-in-loop 1000) 40) "the await shape: +2,017 measured"))
