;; vs-test-timeout: 300
(ns numerics-strings-bench
  (:require [clojure.test :refer [deftest is testing]]))

;; Benchmark harness for the numerics/strings PERFORMANCE gaps (NS-6, NS-7, NS-8).
;; Plan: docs/test-plans/numerics-strings-test-plan.md.
;;
;; j.slaa.us is a shared 4-core box: this file reports RATIOS and per-op
;; costs, not absolutes. Each timed loop warms up once, runs 3x, median taken.
;; Allocation counts come from the in-module kernel census
;; (js/kr.alloc_class_audit: live blocks per class 0-15 in indices 0-15).
;; get-slab-census is NOT usable here: it is ^:platform-only (host js/V),
;; and trips under plain wasmtime (RUN-TRIP js/V.getSlabCensus).
;;
;; Allocation methodology: the loops HOLD every result box they allocate
;; (vector-hold). Without the hold, freed blocks are reused and the census
;; delta collapses (MEASURED: 1k-iter sum loop cold -> 2040 blocks, warm ->
;; ~77). With the hold the number is deterministic across runs (4171 x3).
;; The holder vector's own nodes are a constant overhead, so before/after
;; comparisons are clean; the reported per-op cost is labeled accordingly.

;; ── measurement ──────────────────────────────────────────────────────────

(defn now-ms [] (System/currentTimeMillis))

(defn median3 [a b c]
  (nth (sort [a b c]) 1))

(defn time3
  "Warm up once, run f three times, answer the median wall ms."
  [f]
  (f)
  (let [t0 (now-ms) _ (f) t1 (now-ms)
        _ (f) t2 (now-ms)
        _ (f) t3 (now-ms)]
    ;; t0->t1 is run 1, t1->t2 run 2, t2->t3 run 3
    (median3 (- t1 t0) (- t2 t1) (- t3 t2))))

(defn live-blocks [census-vec]
  (reduce + (take 16 census-vec)))

(defn census-delta
  "Net new live blocks (classes 0-15) allocated by (f)."
  [f]
  (let [before (js/kr.alloc_class_audit)
        _ (f)
        after (js/kr.alloc_class_audit)]
    (- (live-blocks after) (live-blocks before))))

(defn bench-allocs
  "Deterministic block count for thunk: warms the holder path, then measures."
  [thunk]
  (thunk)
  (census-delta thunk))

;; ── NS-6: every arithmetic op boxes through the tower ────────────────────

(defn sum-loop [n]
  (loop [i 0 acc 0]
    (if (< i n) (recur (inc i) (+ acc i)) acc)))

(defn sum-hold [n]
  (loop [i 0 acc 0 h []]
    (if (< i n)
      (let [ni (inc i) na (+ acc i)]
        (recur ni na (conj h ni na)))
      (count h))))

(deftest ns6-bench-arith-boxing
  (testing "sanity: the loop is not dead code"
    (is (= 49995000 (sum-loop 10000))))
  (let [ms (time3 (fn [] (sum-loop 1000000)))
        blocks (bench-allocs (fn [] (sum-hold 1000)))
        ;; 2 arith ops per iter (inc, +); blocks include the holder's nodes.
        per-op (/ (double blocks) (* 1000 2))]
    (println {:benchmark "ns6-bench-arith-boxing"
              :iters 1000000 :median-ms ms
              :alloc-iters 1000 :alloc-blocks blocks
              :allocs-per-op per-op
              :note "allocs/op incl. holder-vector nodes (constant); today > 0: every + boxes"})))

(def mixed-ops [1/2 1N 1.5])

(defn mixed-loop [n]
  (loop [i 0 acc 0]
    (if (< i n)
      (recur (inc i) (+ acc (nth mixed-ops (mod i 3))))
      acc)))

(defn mixed-hold [n]
  (loop [i 0 acc 0 h []]
    (if (< i n)
      (let [na (+ acc (nth mixed-ops (mod i 3)))]
        (recur (inc i) na (conj h na)))
      (count h))))

(deftest ns6-bench-mixed-tower-arith
  (testing "sanity"
    (is (= 1999.5 (mixed-loop 2000))))
  (let [ms (time3 (fn [] (mixed-loop 200000)))
        blocks (bench-allocs (fn [] (mixed-hold 1000)))
        per-op (/ (double blocks) 1000)]
    (println {:benchmark "ns6-bench-mixed-tower-arith"
              :iters 200000 :median-ms ms
              :alloc-iters 1000 :alloc-blocks blocks
              :allocs-per-op per-op
              :note "1 mixed-category + per iter; ratios dominate via BigInt num/den"})))

;; ── NS-7: charCodeAt boxing ──────────────────────────────────────────────
;; Site CONFIRMED and FIXED 2026-10-11 (numerics-strings phase 2); the fix is pinned by
;; vs/test/vs/charcodeat_boxing_test.vs (L10 C20: blocks attributable to .charCodeAt per byte < 0.05, asserted
;; — this bench only prints the ratio). The
;; fresh-allocation site was the string-method arms slen/cca, which boxed
;; through the raw runtime_box_i32 import (a fresh block per call) instead
;; of the small-int cache (cbox_i32) -- the test-impl bench measured ~1 fresh
;; box/byte for charCodeAt itself (3.07 blocks/byte for the whole
;; charCodeAt+inc++ loop). slen/cca now box through cbox_i32
;; (program_runtime.vs). This
;; benchmark is the before/after instrument: expect allocs/byte to drop by
;; ~1 after the kernel rebuild (the loop's +/inc cost remains).

(def scan-1mb (apply str (repeat 1048576 "a")))

(defn char-scan [s]
  (let [n (count s)]
    (loop [i 0 sum 0]
      (if (< i n)
        (recur (inc i) (+ sum (.charCodeAt s i)))
        sum))))

(defn scan-hold [s]
  (let [n (count s)]
    (loop [i 0 h []]
      (if (< i n)
        (recur (inc i) (conj h (.charCodeAt s i)))
        (count h)))))

(deftest ns7-bench-char-scan-boxing
  (testing "sanity"
    (is (= 294 (char-scan "abc")))
    (is (= (* 97 1048576) (char-scan scan-1mb))))
  (let [ms (time3 (fn [] (char-scan scan-1mb)))
        ;; alloc sample on 10k bytes (the per-byte rate is the metric; larger
        ;; holder vectors exhaust the slab after the earlier benchmarks)
        sample (apply str (repeat 10000 "a"))
        blocks (bench-allocs (fn [] (scan-hold sample)))
        per-byte (/ (double blocks) 10000)]
    (println {:benchmark "ns7-bench-char-scan-boxing"
              :bytes 1048576 :median-ms ms
              :alloc-bytes 10000 :alloc-blocks blocks
              :allocs-per-byte per-byte
              :note "loop does charCodeAt+inc++ per byte; compare against ns6 per-op to isolate charCodeAt"})))

;; ── NS-8: user-ns arithmetic misses the backend inline arms ──────────────

(defn add-loop-routed [n]
  (loop [i 0 acc 0]
    (if (< i n) (recur (inc i) (+ acc i)) acc)))

(defn add-loop-direct [n]
  (loop [i 0 acc 0]
    (if (< i n) (recur (inc i) (vs.core/num-add acc i)) acc)))

(deftest ns8-bench-user-ns-vs-inline-arith
  (testing "sanity: both loops agree"
    (is (= 49995000 (add-loop-routed 10000)))
    (is (= 49995000 (add-loop-direct 10000))))
  (let [ms-routed (time3 (fn [] (add-loop-routed 1000000)))
        ms-direct (time3 (fn [] (add-loop-direct 1000000)))
        ratio (/ (double ms-routed) (double ms-direct))]
    (println {:benchmark "ns8-bench-user-ns-vs-inline-arith"
              :iters 1000000
              :median-ms-routed ms-routed
              :median-ms-direct-tower ms-direct
              :ratio ratio
              :note (str "ratio ~1 today confirms + routes through vs.core/num-add; "
                         "the i32.add inline arm is unreachable from user namespaces "
                         "(analyzer rewrites first); this benchmark is the before/after "
                         "instrument for the fix")})))

(deftest ns8-routing-assertion
  (testing "user-ns + routes through vs.core/num-add (tower), missing the backend inline arms"
    ;; The routed target is the tower's row. type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11):
    ;; the num-add row wraps at 64 bits in every program; a user-ns + is that row, or under --long-overflow throw the
    ;; num-addx row, which throws "long overflow". Before: both threw ArithmeticException ("integer overflow")
    (is (= 3 (vs.core/num-add 1 2)))
    (is (= -9223372036854775808 (vs.core/num-add 9223372036854775807 1)))
    ;; User-ns + behaves identically -- same values, the 64-bit wrap. A hit on the backend's raw i32.add inline arm
    ;; would wrap at 32 bits (w5-emit-arith emits unchecked i32.add; jit_wasm.vs:4348).
    (is (= 3 (+ 1 2)))
    (is (= (vs.core/num-add 100 200) (+ 100 200)))
    (is (= 4294967296 (+ 2147483648 2147483648)) "no 32-bit wrap")
    (is (= (if (= :throw (vs.core/long-overflow-mode)) "long overflow" -9223372036854775808)
           (try (+ 9223372036854775807 1) (catch ArithmeticException e (ex-message e))))))
  ;; Mechanism (documented, verified at the WAT level during test authoring):
  ;; analyzer.vs num-arith-name (:6772) rewrites clojure.core/+ to
  ;; vs.core/num-add for user namespaces (num-full-name); the JIT/AOT inline
  ;; arms (w5-arith?, jit_wasm.vs:4217; backend.vs:1854) match only the raw
  ;; "+"/"-"/"*", so the renamed call always takes the boxed tower. A compiled
  ;; user-ns (+ acc i) loop shows calls and no i32.add in its body.
  ;; After the fix: either the backend inlines vs.core/num-add too, or the
  ;; analyzer stops renaming where the backend can inline -- then this test's
  ;; overflow-throw assertion still holds (checked), and the benchmark above
  ;; shows the speedup.
  )
