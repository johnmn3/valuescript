;; vs-test-timeout: 300
(ns l10.charcodeat-boxing-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L10 C20 (NS-7) — `.charCodeAt` on an ASCII string allocates no block per call: the blocks attributable to .charCodeAt
;; over a 10,000-byte scan are fewer than 0.05 per byte.
;; Contract: VSv1's .charCodeAt answered an unboxed number (0 allocations);:368 (P1 #10
;; "charCodeAt skips small-int cache"); docs/test-plans/numerics-strings-test-plan.md:352-353 ("fixed = allocs/byte < 0.05").
;; Measurement (blocks, never timings, so load does not move it): the live-block delta (classes 0-15) of
;; js/kr.alloc_class_audit across a loop that conj's every .charCodeAt result into a vector, minus the same loop conj'ing
;; the index — the hold makes the count deterministic. Fails on a builder whose slen/cca box through the raw
;; runtime_box_i32 import instead of the small-int cache cbox_i32 (program_runtime.vs): baseline 1.0033 blocks/byte.

(defn live-blocks [census-vec] (reduce + (take 16 census-vec)))

(defn census-delta
  "Net new live blocks (classes 0-15) allocated by (f)."
  [f]
  (let [before (js/kr.alloc_class_audit)
        _ (f)
        after (js/kr.alloc_class_audit)]
    (- (live-blocks after) (live-blocks before))))

(defn bench-allocs [thunk] (thunk) (census-delta thunk))

(defn scan-hold-code [s]
  (let [n (count s)]
    (loop [i 0 h []]
      (if (< i n)
        (recur (inc i) (conj h (.charCodeAt s i)))
        (count h)))))

(defn scan-hold-index [s]
  (let [n (count s)]
    (loop [i 0 h []]
      (if (< i n)
        (recur (inc i) (conj h i))
        (count h)))))

(defn charcodeat-attributable-per-byte [n]
  (let [s (apply str (repeat n "a"))
        with-code (bench-allocs (fn [] (scan-hold-code s)))
        with-index (bench-allocs (fn [] (scan-hold-index s)))]
    (/ (double (- with-code with-index)) n)))

(deftest c20-charcodeat-allocates-no-block-per-byte
  (is (< (charcodeat-attributable-per-byte 10000) 0.05)))
