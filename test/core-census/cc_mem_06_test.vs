;; CC-MEM-06 — `wasm-memory-read-u64` returns BigInt-valued integer.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: write u64-max (18446744073709551615) at offset 0 via wasm-memory-write-u64;
;;   read back with wasm-memory-read-u64; assert numeric equality with the written
;;   value and that it is not truncated to 53 bits.
;; Expected (VSv1): getBigUint64(...,true) → JS BigInt
;;   (1b37d45e:src/vs/runtime.js:2550, :2663). This test pins 64-bit RANGE, not the
;;   exact value type: the BigInt↔Long coercion rules are owned by the numerics-strings
;;   plan (see plan §Can't-test). Numeric equality (= 18446744073709551615N got) must
;;   hold regardless of whether the impl answers a BigInt or a Long.
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-06-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest u64-full-range-preserved
  (testing "u64-max round-trips without 53-bit truncation"
    (wasm-memory-write-u64 mem 0 18446744073709551615N)
    (let [v (wasm-memory-read-u64 mem 0)]
      (is (= 18446744073709551615N v) "numeric equality at full 64-bit range")
      (is (not= 18446744073709552000N v) "not rounded to f64 precision"))))
