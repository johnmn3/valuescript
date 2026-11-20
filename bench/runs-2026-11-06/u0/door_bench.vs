;; Unit 0 item 4 (cspeed/PLAN.md §3): THE DOOR MICROBENCH — the "before" figures for Unit 2's tuple.
;; Constructing (->Stats …) against [a b c d], and reading (.-sum s) against (nth v 1), with a ^:long and a ^:int32 Stats.
;; Today's macros.vs -leg-hint-code (:1925-1926) knows int32 / float64 / boolean / ref only, so ^:long is not read and every
;; StatsL field is a REF field (code 4, a boxed Long in a 64-B slot, macros.vs -leg-size :1965); StatsI's are 4-B int32
;; slots, each value coerced by (unchecked-int …) (macros.vs -leg-coerce :1915-1921): valid only while every value fits
;; 32 bits — here i < N = 500,000 and the read loops add 2·N at most.
;; Each case runs REPS times over N ops in its own defn and prints `<case> rep <k> <ns per op>`; `loop-only` is the loop
;; with no construction or read (the same carried value), so a case's own cost is its figure minus loop-only's.
;; usage: vs-wasm-leg --cli compile door_bench.vs -o door_bench.wasm; wasmtime run -W threads=y -W shared-memory=y
;;        -W exceptions=y -W max-wasm-stack=67108864 door_bench.wasm
(ns door-bench)

(deftype StatsL [^:long mn ^:long sum ^:long mx ^:long cnt])
(deftype StatsI [^:int32 mn ^:int32 sum ^:int32 mx ^:int32 cnt])

(def N 500000)
(def REPS 3)

;; one construction each, as its own fn: the functions wasm2wat counts (count_instrs.py)
(defn mk-vec [a b c d] [a b c d])
(defn mk-statsl [a b c d] (->StatsL a b c d))
(defn mk-statsi [a b c d] (->StatsI a b c d))
;; one read each
(defn rd-vec [v] (nth v 1))
(defn rd-sum [s] (.-sum s))

;; ── construction: the last value carried, so no construction is dead ──
(defn loop-only [n]
  (loop [i 0 x 0] (if (< i n) (recur (inc i) i) x)))
(defn build-vec [n]
  (loop [i 0 x nil] (if (< i n) (recur (inc i) [i i i i]) x)))
(defn build-statsl [n]
  (loop [i 0 x nil] (if (< i n) (recur (inc i) (->StatsL i i i i)) x)))
(defn build-statsi [n]
  (loop [i 0 x nil] (if (< i n) (recur (inc i) (->StatsI i i i i)) x)))

;; ── reads: one value read n times, summed ──
(defn read-only [n v]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc 2)) acc)))
(defn read-vec [n v]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v 1))) acc)))
(defn read-sum [n s]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.-sum s))) acc)))

(defn report [label k n dt check]
  (println label "rep" k (/ (double dt) n) "ns/op" "check" check))

(defn run-builds [k]
  (let [t0 (System/nanoTime) x (loop-only N) t1 (System/nanoTime)]
    (report "loop-only" k N (- t1 t0) x))
  (let [t0 (System/nanoTime) x (build-vec N) t1 (System/nanoTime)]
    (report "construct-vec[a b c d]" k N (- t1 t0) (nth x 1)))
  (let [t0 (System/nanoTime) x (build-statsl N) t1 (System/nanoTime)]
    (report "construct-StatsL(^:long)" k N (- t1 t0) (.-sum x)))
  (let [t0 (System/nanoTime) x (build-statsi N) t1 (System/nanoTime)]
    (report "construct-StatsI(^:int32)" k N (- t1 t0) (.-sum x))))

(def v4 [1 2 3 4])
(def sl (->StatsL 1 2 3 4))
(def si (->StatsI 1 2 3 4))

(defn run-reads [k]
  (let [t0 (System/nanoTime) x (read-only N v4) t1 (System/nanoTime)]
    (report "read-loop-only" k N (- t1 t0) x))
  (let [t0 (System/nanoTime) x (read-vec N v4) t1 (System/nanoTime)]
    (report "read-(nth v 1)" k N (- t1 t0) x))
  (let [t0 (System/nanoTime) x (read-sum N sl) t1 (System/nanoTime)]
    (report "read-(.-sum StatsL)" k N (- t1 t0) x))
  (let [t0 (System/nanoTime) x (read-sum N si) t1 (System/nanoTime)]
    (report "read-(.-sum StatsI)" k N (- t1 t0) x)))

(println "door-bench N" N "reps" REPS)
(println "one each:" (mk-vec 1 2 3 4) (.-sum (mk-statsl 1 2 3 4)) (.-sum (mk-statsi 1 2 3 4))
         (rd-vec [1 2 3 4]) (rd-sum (mk-statsl 1 2 3 4)) (rd-sum (mk-statsi 1 2 3 4)))
(loop [k 1]
  (when (<= k REPS)
    (run-builds k)
    (run-reads k)
    (recur (inc k))))
