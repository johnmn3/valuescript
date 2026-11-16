;; vs-test-timeout: 180
(ns cm.flat-read-levers-test
  "Lane M, cost-model — the tests that would prove the emitter and kernel changes of NOTES.md §7.

   RED BY DESIGN on the builder of main e62199fce (2026-11-16): each deftest asserts the answer first (it must hold
   before and after) and then the BLOCKS a loop allocates per iteration, read from vs.memstat's per-class laps — class 3
   is the 32-byte number box, class 5 the 128-byte first chunk of a scope's log (tally.vs TALLY_CHUNK_FIRST_CLASS) —
   so the verdict is a count, not a timing, and load on the box does not move it. `blocks10` answers
   [class-3 blocks x 10 / iteration, class-5 blocks x 10 / iteration]; [0 0] is a loop that boxes nothing and never
   materializes its scope. Not in the suite: it lives beside the notes until a change it names lands."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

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
;; change 7a — a keep opens no log: a def read of a counted value
(defn L-def [v k] (loop [i 0 s 0] (if (< i k) (recur (inc i) (if (nil? g-vec) s (inc s))) s)))
;; change 7 — a scope that never materialized closes with no keep: nth of a STORED counted element (a box past 4,095)
(defn L-nth-stored [v k] (loop [i 0 s 0] (if (< i k) (let [j (bit-and i 1023)] (recur (inc i) (if (nil? (nth v j)) s (inc s)))) s)))
(defn kid [x] x)

(def s64 (apply str (repeat 8000 "abcdefgh")))
(def vl (loop [i 0 v (transient [])] (if (< i 1024) (recur (inc i) (conj! v i)) (persistent! v))))
(def vbig (loop [i 0 v (transient [])] (if (< i 1024) (recur (inc i) (conj! v (+ i 100000))) (persistent! v))))
(def w (let [a (mmap/reserve! 65536)] (loop [i 0] (when (< i 1024) (mmap/f64! (+ a (* 8 i)) 0.5) (recur (inc i)))) a))

(deftest change-1-the-inliners-let-is-typed
  (is (= 1010000 (L-helper s64 n)))
  (is (= [0 0] (blocks10 L-helper s64 n)) "a helper called with a computed index boxes nothing"))

(deftest change-2-a-boxed-sink-boxes-once
  (is (= n (L-arg-small nil n)))
  (is (= [0 0] (blocks10 L-arg-small nil n)) "an argument computed to a small number boxes nothing")
  (is (= [10 10] (blocks10 L-arg-big nil n)) "an argument computed past 4,095 is one box"))

(deftest change-3-a-declared-field-beats-a-reserved-name
  (is (= 70000 (L-id (Rid. 7 2.5) n)))
  (is (= [0 0] (blocks10 L-id (Rid. 7 2.5) n)) "an int32 field named id reads in the rung"))

(deftest change-4-a-float64-field-reads-in-the-rung
  (is (= 25000.0 (L-f64 (Pt. 7 2.5) n)))
  (is (= [0 0] (blocks10 L-f64 (Pt. 7 2.5) n)) "a float64 field summed boxes nothing"))

(deftest change-5-an-f64-memory-arm
  (is (= 5000.0 (L-mf64 w n)))
  (is (= [0 0] (blocks10 L-mf64 w n)) "mmap/f64 summed boxes nothing"))

(deftest change-6-long-takes-a-boxed-operand
  (is (= (L-long vl 1024) 523776))
  (is (= [0 0] (blocks10 L-long vl n)) "(+ s (long (nth v j))) keeps the sum raw"))

(deftest change-7a-a-keep-opens-no-log
  (is (= n (L-def nil n)))
  (is (= 0 (nth (blocks10 L-def nil n) 1)) "a def read of a vector allocates no log chunk"))

(deftest change-7-a-never-materialized-scope-keeps-nothing
  (is (= n (L-nth-stored vbig n)))
  (is (= [0 0] (blocks10 L-nth-stored vbig n)) "nth of a stored box past 4,095 allocates no log chunk in its caller"))
