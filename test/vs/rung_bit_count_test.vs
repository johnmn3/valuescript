;; gaps: perf-1brc-emitter E4 · the bit counts on the unboxed rung
(ns rung-bit-count-test
  "perf-1brc-emitter E4: (Long/numberOfTrailingZeros x) (Long/bitCount x) (Long/numberOfLeadingZeros x). On a proven long in a rung
   frame each is one wasm instruction (jit_wasm.vs THE BIT COUNTS IN THE RUNG: i64.ctz · i64.popcnt · i64.clz); anywhere else the
   java.lang.Long shim answers (src/java/lang/Long.vs, over the two limbs). Before E4 the first two did not exist (an unresolved
   callee: the program trapped) and the third was the shim's limb loop on every path.

   (1) VALUES: each count of nineteen longs (0, -1, the bounds, the 2^31 / 2^32 edges, the SWAR constants), on the rung (a frame
   whose loop local starts at the literal) and boxed (mapped over a vector) — every row the JDK's answer (MEASURED: this file run
   under babashka, every assertion of (1) green). (2) ALLOCATION: a loop summing a count over 200,000 longs allocates under 1,000 slab
   blocks — the rung row, not the shim's call (whose limbs and vector allocate on every iteration)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- ntz0 [] (loop [t 0 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz1 [] (loop [t 1 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz2 [] (loop [t -1 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz3 [] (loop [t 2 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz4 [] (loop [t 8 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz5 [] (loop [t 255 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz6 [] (loop [t 256 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz7 [] (loop [t 65536 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz8 [] (loop [t 2147483647 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz9 [] (loop [t -2147483648 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz10 [] (loop [t 2147483648 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz11 [] (loop [t 4294967296 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz12 [] (loop [t 6442450944 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz13 [] (loop [t 72340172838076673 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz14 [] (loop [t -9187201950435737472 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz15 [] (loop [t 9223372036854775807 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz16 [] (loop [t -9223372036854775808 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz17 [] (loop [t 123456789012 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- ntz18 [] (loop [t -123456789012 n 1] (if (< 0 n) (recur (Long/numberOfTrailingZeros t) (dec n)) t)))
(defn- pop0 [] (loop [t 0 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop1 [] (loop [t 1 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop2 [] (loop [t -1 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop3 [] (loop [t 2 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop4 [] (loop [t 8 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop5 [] (loop [t 255 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop6 [] (loop [t 256 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop7 [] (loop [t 65536 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop8 [] (loop [t 2147483647 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop9 [] (loop [t -2147483648 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop10 [] (loop [t 2147483648 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop11 [] (loop [t 4294967296 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop12 [] (loop [t 6442450944 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop13 [] (loop [t 72340172838076673 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop14 [] (loop [t -9187201950435737472 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop15 [] (loop [t 9223372036854775807 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop16 [] (loop [t -9223372036854775808 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop17 [] (loop [t 123456789012 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- pop18 [] (loop [t -123456789012 n 1] (if (< 0 n) (recur (Long/bitCount t) (dec n)) t)))
(defn- nlz0 [] (loop [t 0 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz1 [] (loop [t 1 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz2 [] (loop [t -1 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz3 [] (loop [t 2 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz4 [] (loop [t 8 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz5 [] (loop [t 255 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz6 [] (loop [t 256 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz7 [] (loop [t 65536 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz8 [] (loop [t 2147483647 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz9 [] (loop [t -2147483648 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz10 [] (loop [t 2147483648 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz11 [] (loop [t 4294967296 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz12 [] (loop [t 6442450944 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz13 [] (loop [t 72340172838076673 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz14 [] (loop [t -9187201950435737472 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz15 [] (loop [t 9223372036854775807 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz16 [] (loop [t -9223372036854775808 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz17 [] (loop [t 123456789012 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))
(defn- nlz18 [] (loop [t -123456789012 n 1] (if (< 0 n) (recur (Long/numberOfLeadingZeros t) (dec n)) t)))

(def vals [0 1 -1 2 8 255 256 65536 2147483647 -2147483648 2147483648 4294967296 6442450944 72340172838076673 -9187201950435737472 9223372036854775807 -9223372036854775808 123456789012 -123456789012])

(deftest ntz-on-the-rung
  (is (= 64 (ntz0)) "(Long/numberOfTrailingZeros 0)")
  (is (= 0 (ntz1)) "(Long/numberOfTrailingZeros 1)")
  (is (= 0 (ntz2)) "(Long/numberOfTrailingZeros -1)")
  (is (= 1 (ntz3)) "(Long/numberOfTrailingZeros 2)")
  (is (= 3 (ntz4)) "(Long/numberOfTrailingZeros 8)")
  (is (= 0 (ntz5)) "(Long/numberOfTrailingZeros 255)")
  (is (= 8 (ntz6)) "(Long/numberOfTrailingZeros 256)")
  (is (= 16 (ntz7)) "(Long/numberOfTrailingZeros 65536)")
  (is (= 0 (ntz8)) "(Long/numberOfTrailingZeros 2147483647)")
  (is (= 31 (ntz9)) "(Long/numberOfTrailingZeros -2147483648)")
  (is (= 31 (ntz10)) "(Long/numberOfTrailingZeros 2147483648)")
  (is (= 32 (ntz11)) "(Long/numberOfTrailingZeros 4294967296)")
  (is (= 31 (ntz12)) "(Long/numberOfTrailingZeros 6442450944)")
  (is (= 0 (ntz13)) "(Long/numberOfTrailingZeros 72340172838076673)")
  (is (= 7 (ntz14)) "(Long/numberOfTrailingZeros -9187201950435737472)")
  (is (= 0 (ntz15)) "(Long/numberOfTrailingZeros 9223372036854775807)")
  (is (= 63 (ntz16)) "(Long/numberOfTrailingZeros -9223372036854775808)")
  (is (= 2 (ntz17)) "(Long/numberOfTrailingZeros 123456789012)")
  (is (= 2 (ntz18)) "(Long/numberOfTrailingZeros -123456789012)"))

(deftest ntz-boxed
  (is (= [64 0 0 1 3 0 8 16 0 31 31 32 31 0 7 0 63 2 2] (mapv #(Long/numberOfTrailingZeros %) vals))))

(deftest pop-on-the-rung
  (is (= 0 (pop0)) "(Long/bitCount 0)")
  (is (= 1 (pop1)) "(Long/bitCount 1)")
  (is (= 64 (pop2)) "(Long/bitCount -1)")
  (is (= 1 (pop3)) "(Long/bitCount 2)")
  (is (= 1 (pop4)) "(Long/bitCount 8)")
  (is (= 8 (pop5)) "(Long/bitCount 255)")
  (is (= 1 (pop6)) "(Long/bitCount 256)")
  (is (= 1 (pop7)) "(Long/bitCount 65536)")
  (is (= 31 (pop8)) "(Long/bitCount 2147483647)")
  (is (= 33 (pop9)) "(Long/bitCount -2147483648)")
  (is (= 1 (pop10)) "(Long/bitCount 2147483648)")
  (is (= 1 (pop11)) "(Long/bitCount 4294967296)")
  (is (= 2 (pop12)) "(Long/bitCount 6442450944)")
  (is (= 8 (pop13)) "(Long/bitCount 72340172838076673)")
  (is (= 8 (pop14)) "(Long/bitCount -9187201950435737472)")
  (is (= 63 (pop15)) "(Long/bitCount 9223372036854775807)")
  (is (= 1 (pop16)) "(Long/bitCount -9223372036854775808)")
  (is (= 18 (pop17)) "(Long/bitCount 123456789012)")
  (is (= 45 (pop18)) "(Long/bitCount -123456789012)"))

(deftest pop-boxed
  (is (= [0 1 64 1 1 8 1 1 31 33 1 1 2 8 8 63 1 18 45] (mapv #(Long/bitCount %) vals))))

(deftest nlz-on-the-rung
  (is (= 64 (nlz0)) "(Long/numberOfLeadingZeros 0)")
  (is (= 63 (nlz1)) "(Long/numberOfLeadingZeros 1)")
  (is (= 0 (nlz2)) "(Long/numberOfLeadingZeros -1)")
  (is (= 62 (nlz3)) "(Long/numberOfLeadingZeros 2)")
  (is (= 60 (nlz4)) "(Long/numberOfLeadingZeros 8)")
  (is (= 56 (nlz5)) "(Long/numberOfLeadingZeros 255)")
  (is (= 55 (nlz6)) "(Long/numberOfLeadingZeros 256)")
  (is (= 47 (nlz7)) "(Long/numberOfLeadingZeros 65536)")
  (is (= 33 (nlz8)) "(Long/numberOfLeadingZeros 2147483647)")
  (is (= 0 (nlz9)) "(Long/numberOfLeadingZeros -2147483648)")
  (is (= 32 (nlz10)) "(Long/numberOfLeadingZeros 2147483648)")
  (is (= 31 (nlz11)) "(Long/numberOfLeadingZeros 4294967296)")
  (is (= 31 (nlz12)) "(Long/numberOfLeadingZeros 6442450944)")
  (is (= 7 (nlz13)) "(Long/numberOfLeadingZeros 72340172838076673)")
  (is (= 0 (nlz14)) "(Long/numberOfLeadingZeros -9187201950435737472)")
  (is (= 1 (nlz15)) "(Long/numberOfLeadingZeros 9223372036854775807)")
  (is (= 0 (nlz16)) "(Long/numberOfLeadingZeros -9223372036854775808)")
  (is (= 27 (nlz17)) "(Long/numberOfLeadingZeros 123456789012)")
  (is (= 0 (nlz18)) "(Long/numberOfLeadingZeros -123456789012)"))

(deftest nlz-boxed
  (is (= [64 63 0 62 60 56 55 47 33 0 32 31 31 7 0 1 0 27 0] (mapv #(Long/numberOfLeadingZeros %) vals))))

(defn- sum-ntz [] (loop [i 1 acc 0] (if (< i 200001) (recur (inc i) (+ acc (Long/numberOfTrailingZeros i))) acc)))
(defn- sum-pop [] (loop [i 0 acc 0] (if (< i 200000) (recur (inc i) (+ acc (Long/bitCount i))) acc)))
(defn- sum-nlz [] (loop [i 1 acc 0] (if (< i 200001) (recur (inc i) (+ acc (Long/numberOfLeadingZeros i))) acc)))

;; ── (2) ALLOCATION — VS-only: vs.core's allocation tracking (jit_long_rung_test.vs's measure) ──────────────────────────────────────
(defn- blocks-allocated
  "[the value of (f) the blocks it allocated]"
  [f]
  (vs.core/start-alloc-tracking)
  (let [r (f)
        rows (vs.core/stop-alloc-tracking)]
    [r (reduce (fn [s row] (+ s (:allocs row))) 0 rows)]))

(def alloc-bound 1000)

(deftest ntz-runs-unboxed
  (let [[r n] (blocks-allocated sum-ntz)]
    (is (= 199994 r) "the sum over 200,000 longs")
    (is (< n alloc-bound) (str "allocated " n " blocks over 200,000 iterations"))))

(deftest pop-runs-unboxed
  (let [[r n] (blocks-allocated sum-pop)]
    (is (= 1730048 r) "the sum over 200,000 longs")
    (is (< n alloc-bound) (str "allocated " n " blocks over 200,000 iterations"))))

(deftest nlz-runs-unboxed
  (let [[r n] (blocks-allocated sum-nlz)]
    (is (= 9462125 r) "the sum over 200,000 longs")
    (is (< n alloc-bound) (str "allocated " n " blocks over 200,000 iterations"))))

