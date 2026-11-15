(ns g1-y5-lazy-cost
  "G1 Y5, the BASIS of the expected speed ratio before the cut measures the fix (rule 19: an estimate is a measurement):
   per carrier — make it, force it (the thunk runs), read it twice more — the plain-flag protocol the carrier had
   (three words written in place: an object-array) against the atom protocol of g1_y5_lazy_protocol_mirror.vs (the
   public deref / compare-and-set!, heavier than the fix's own rows under the writer's pin), N carriers each, three
   rounds alternating, System/nanoTime around each. Prints `flag <ns>/carrier atom <ns>/carrier` per round and a check
   sum that must read 3N(N-1)/2 for both."
  (:require [vs.thread :refer [worker-id]]))
(def n 20000)
(defn flag-mk [f] (let [o (object-array 3)] (aset o 0 f) (aset o 1 0) (aset o 2 nil) o))
(defn flag-force [o]
  (if (= 1 (aget o 1))
    (aget o 2)
    (let [v ((aget o 0))] (aset o 2 v) (aset o 1 1) (aset o 0 nil) v)))
(defn atom-mk [f] (atom [0 f]))
(defn atom-force [a]
  (loop []
    (let [s @a
          t (nth s 0)]
      (if (= t 2)
        (nth s 1)
        (if (= t 0)
          (let [f (nth s 1)
                c [1 (worker-id) f]]
            (if (compare-and-set! a s c)
              (let [r (f)]
                (if (compare-and-set! a c [2 r]) r (recur)))
              (recur)))
          (recur))))))
(defn run [mk force]
  (loop [i 0 acc 0]
    (if (< i n)
      (let [c (mk (fn [] i))]
        (recur (inc i) (+ acc (force c) (force c) (force c))))
      acc)))
(defn timed [mk force]
  (let [t0 (System/nanoTime)
        s (run mk force)
        t1 (System/nanoTime)]
    [(quot (- t1 t0) n) s]))
(dotimes [round 3]
  (let [[fa sa] (timed flag-mk flag-force)
        [aa sb] (timed atom-mk atom-force)]
    (println "round" round "flag" fa "ns/carrier atom" aa "ns/carrier sums" sa sb "want" (quot (* 3 n (- n 1)) 2))))
