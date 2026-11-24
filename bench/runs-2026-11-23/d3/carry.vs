;; lane D3: does a loop that carries a slab-offset local mint a 128-B block (its carry scope's keep block) per entry?
(ns carry
  (:require [vs.memstat :as m]))
(def v ["a" "b" "c" "d"])
(defn step-loop [v i0 x0] (loop [i i0 x x0] (if (< i 3) (recur (inc i) (nth v i)) x)))
(defn step-loop-i [v i0 x0] (loop [i i0] (if (< i 3) (recur (inc i)) x0)))
(defn step-rec [v i x] (if (< i 3) (step-rec v (inc i) (nth v i)) x))
(defn step-frecur [v i x] (if (< i 3) (recur v (inc i) (nth v i)) x))
(defn row [label f n]
  (m/lap!)
  (let [t0 (System/nanoTime)
        r (loop [k 0 acc nil] (if (< k n) (recur (inc k) (f v 0 "z")) acc))
        t (/ (- (System/nanoTime) t0) 1000000.0)
        lap (m/lap!)]
    (println (str "ROW " label " r=" r " ns/call=" (long (/ (* t 1000000.0) n)) " allocs-by-class=" (subvec lap 0 15)))))
(m/lap!)
(doseq [n [1000 100000]]
  (row "loop-carry-offset" step-loop n)
  (row "loop-carry-int-only" step-loop-i n)
  (row "self-call" step-rec n)
  (row "fn-recur" step-frecur n))
(println "DONE")
