;; gaps: perf-1brc-emitter E2 · a parameter read only in a memory arm's operands is guarded
(ns rung-param-arm-test
  "perf-1brc-emitter E2: the parameter guard (jit_wasm.vs w5-guard-scan) counts a memory arm's operands as consumed whatever the arm's
   own position, so a parameter a loop reads only inside an arm's address — a load in a value position, a store in a `do` — is tested
   once at entry and read unboxed. Before E2 only a parameter feeding a loop binding or a recur argument was guarded: such a loop ran
   every address through the boxed tower (perf-1brc-stream §4.2, MEASURED: 64 allocator events a row, the 2 GiB ceiling after
   1.2 M rows; the bench carried `b b0` / `w w0` as loop bindings to get around it).

   (1) VALUES: the bytes stored and summed through the arms are what was written. (2) ALLOCATION: each loop of 50,000 iterations
   allocates under 1,000 slab blocks (an unguarded address is a fresh INT32 box per iteration: the window lies past the raw-scalar
   range). VS-only, as vs/test/vs/mmap_arms_test.vs: the arms are the cross-process mmap tier's."
  (:require [clojure.test :refer [deftest is]]))

(def w (mmap/reserve! 65536))

;; the parameter `a` appears only inside the arms' addresses
(defn- fill-u8 [a n v] (loop [i 0] (if (< i n) (do (mmap/u8! (unchecked-add a i) v) (recur (unchecked-inc i))) i)))
(defn- sum-u8 [a n] (loop [i 0 s 0] (if (< i n) (recur (unchecked-inc i) (unchecked-add s (mmap/u8 (unchecked-add a i)))) s)))
(defn- sum-i32 [a n] (loop [i 0 s 0] (if (< i n) (recur (unchecked-inc i) (unchecked-add s (mmap/i32 (unchecked-add a (bit-shift-left (bit-and i 1023) 2))))) s)))

(defn- blocks-allocated
  "[the value of (f) the blocks it allocated]"
  [f]
  (vs.core/start-alloc-tracking)
  (let [r (f)
        rows (vs.core/stop-alloc-tracking)]
    [r (reduce (fn [s row] (+ s (:allocs row))) 0 rows)]))

(def alloc-bound 1000)

(deftest the-arms-answer
  (is (= 50000 (fill-u8 w 50000 7)))
  (is (= 350000 (sum-u8 w 50000)))
  (is (= 7 (mmap/u8 (+ w 49999))))
  (is (= 0 (mmap/u8 (+ w 50000))))
  (is (= (* 50000 117901063) (sum-i32 w 50000)) "0x07070707 = 117901063 in every word of the first 4 KiB"))

(deftest a-parameter-only-in-an-address-runs-unboxed
  (let [[r n] (blocks-allocated #(fill-u8 w 50000 9))]
    (is (= 50000 r))
    (is (< n alloc-bound) (str "the store loop allocated " n " blocks over 50,000 iterations")))
  (let [[r n] (blocks-allocated #(sum-u8 w 50000))]
    (is (= 450000 r))
    (is (< n alloc-bound) (str "the load loop allocated " n " blocks over 50,000 iterations")))
  (let [[r n] (blocks-allocated #(sum-i32 w 50000))]
    (is (= (* 50000 151587081) r) "0x09090909 = 151587081")
    (is (< n alloc-bound) (str "the word loop allocated " n " blocks over 50,000 iterations"))))
