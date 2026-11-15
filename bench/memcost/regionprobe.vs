;; MEMCOST-REGION — what an eve region adapter over vs.mmap's arms would cost on VS: the time, and the bytes left in
;; VS's own slab, per raw load / store / CAS on a window of the program's linear memory (mmap/reserve!: consecutive
;; slab regions no allocator hands out — no host needed), values past 4,096 as eve's offsets are.
;;
;;   vs/bin/vs compile vs/bench/memcost/regionprobe.vs -o /tmp/regionprobe.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ /tmp/regionprobe.wasm
;;
;; MEASURED 2026-10-17 (ET), landed core 35bf6049b, 1,000,000 of each:
;;   empty counting loop               473 ns    31 B kept   (the counter, past 4,095, boxed every iteration)
;;   store i32                       1,140 ns   127 B kept
;;   load i32, summed                1,141 ns   159 B kept
;;   atomic load + CAS i32           1,155 ns   127 B kept
;;   a load through a fn call        1,128 ns   159 B kept
;; The arms are calls (program_runtime.vs mm_i32 / mm_cas_i32 …), each result boxed by cbox_i32 past the small-int
;; cache, and a boxed integer crossing a loop binding or a call is a 32 B block nothing reclaims. eve's hot paths
;; (its allocator, HAMT, the retire walk) are integer and region work, so eve's CLJC on VS needs fixed-width integers
;; compiled unboxed and the arms inlined as wasm loads and stores before it can be fast.
  "what an eve region adapter over vs.mmap's arms would cost on VS: time, bytes allocated and kept per raw load/store/CAS
   on a window of the program's own linear memory (mmap/reserve! — no host), offsets past 4,096 as eve's are"
  (:require [vs.memstat :as m]
            [clojure.string :as str]))

(defn now [] (System/nanoTime))
(defn report [what n t0 lap]
  (let [[a f] (m/lap-bytes lap) ms (quot (- (now) t0) 1000000)]
    (println (str "REGION " what " x" n ": " ms " ms (" (quot (* 1000000 ms) n) " ns each), "
                  (quot a n) " B alloc each, " (quot (- a f) n) " B kept each"))))

(def w (mmap/reserve! (* 16 1048576)))
(println "REGION window at" w)
(def n 1000000)

(m/lap!)
(let [t0 (now)]
  (loop [i 0] (when (< i n) (recur (inc i))))
  (report "empty loop" n t0 (m/lap!)))

(let [t0 (now)]
  (loop [i 0] (when (< i n) (mmap/i32! (+ w (* 4 (bit-and i 1048575))) (+ i 100000)) (recur (inc i))))
  (report "store i32 (value past 4,096)" n t0 (m/lap!)))

(let [t0 (now)]
  (let [s (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (mmap/i32 (+ w (* 4 (bit-and i 1048575)))))) s))]
    (report "load i32 (value past 4,096), summed" n t0 (m/lap!))
    (println "REGION sum" s)))

(let [t0 (now)]
  (loop [i 0] (when (< i n)
                (let [a (+ w (* 4 (bit-and i 1048575))) v (mmap/load-i32 a)]
                  (mmap/cas-i32! a v (inc v)))
                (recur (inc i))))
  (report "atomic load + CAS i32" n t0 (m/lap!)))

(defn rd [a] (mmap/i32 a))
(let [t0 (now)]
  (let [s (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (rd (+ w (* 4 (bit-and i 1048575)))))) s))]
    (report "load through a fn call (an adapter's shape)" n t0 (m/lap!))))
