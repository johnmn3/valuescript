(ns cm.flat-read-counts
  "Today's block counts for the loops of proposed-tests/flat_read_levers_test.vs: [class-3 blocks x 10 / iteration,
   class-5 blocks x 10 / iteration] and the loop's answer. The test verb prints a verdict only."
  (:require [vs.memstat :as m]))
(declare kid)
(deftype Pt [^:int32 px ^:float64 py])
(deftype Rid [^:int32 id ^:float64 value])
(def g-vec [1 2 3])
(def n 10000)

(defn blocks10 [f v k]
  (f v 500)
  (m/lap!)
  (f v k)
  (let [lap (m/lap!)] [(quot (* 10 (nth lap 3)) k) (quot (* 10 (nth lap 5)) k)]))

;; change 1 — the inliner's let: a helper called with a computed argument
(defn u16-at [s i] (+ (.charCodeAt s i) (* 256 (.charCodeAt s (+ i 1)))))
(defn L-helper [s k] (loop [i 0 a 0] (if (< i k) (recur (inc i) (+ a (.charCodeAt s (u16-at s (* 2 (bit-and i 1023)))))) a)))
;; change 2 — a boxed sink boxes once: a computed argument of a real call (kid is defined after its callers)
(defn L-arg-small [v k] (loop [i 0 s 0] (if (< i k) (recur (inc i) (if (nil? (kid (bit-and (+ i 100000) 1023))) s (inc s))) s)))
(defn L-arg-big [v k] (loop [i 0 s 0] (if (< i k) (recur (inc i) (if (nil? (kid (+ i 100000))) s (inc s))) s)))
;; change 3 — a declared field beats a reserved property name
(defn L-id [r k] (loop [i 0 s 0] (if (< i k) (recur (inc i) (+ s (.-id r))) s)))
;; change 4 — a float64 field in the rung
(defn L-f64 [r k] (loop [i 0 s 0.0] (if (< i k) (recur (inc i) (+ s (.-py r))) s)))
;; change 5 — an f64 memory arm
(defn L-mf64 [b0 k] (loop [i 0 a 0.0 b b0] (if (< i k) (recur (inc i) (+ a (mmap/f64 (+ b (* 8 (bit-and i 1023))))) b) a)))
;; change 6 — long takes a boxed operand into the rung
(defn L-long [v k] (loop [i 0 s 0] (if (< i k) (let [j (bit-and i 1023)] (recur (inc i) (+ s (long (nth v j))))) s)))
;; change 7 — a keep opens no log: a def read of a counted value
(defn L-def [v k] (loop [i 0 s 0] (if (< i k) (recur (inc i) (if (nil? g-vec) s (inc s))) s)))
;; change 7b — a scope that never materialized closes with no keep: nth of a STORED counted element (a box past 4,095)
(defn L-nth-stored [v k] (loop [i 0 s 0] (if (< i k) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (nth v j)) s (inc s)))) s)))
(defn kid [x] x)

(def s64 (apply str (repeat 8000 "abcdefgh")))
(def vl (loop [i 0 v (transient [])] (if (< i 1024) (recur (inc i) (conj! v i)) (persistent! v))))
(def vbig (loop [i 0 v (transient [])] (if (< i 1024) (recur (inc i) (conj! v (+ i 100000))) (persistent! v))))
(def w (let [a (mmap/reserve! 65536)] (loop [i 0] (when (< i 1024) (mmap/f64! (+ a (* 8 i)) 0.5) (recur (inc i)))) a))


(defn show [what f v] (println (str "COUNT|" what "|" (blocks10 f v n) "|" (f v n))))
(show "change 1: helper, computed index" L-helper s64)
(show "change 2: real call, argument computed to a small number" L-arg-small nil)
(show "change 2: real call, argument computed past 4,095" L-arg-big nil)
(show "change 3: int32 field named id + sum" L-id (Rid. 7 2.5))
(show "change 4: float64 field + double sum" L-f64 (Pt. 7 2.5))
(show "change 5: mmap/f64 + double sum" L-mf64 w)
(show "change 6: (+ s (long (nth v j)))" L-long vl)
(show "change 7: def read of a vector, nil-tested" L-def nil)
(show "change 7b: nth of a stored box past 4,095, nil-tested" L-nth-stored vbig)
