;; CC-MEM-08 — `wasm-memory-write-u64` accepts integers, returns 8.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: (wasm-memory-write-u64 mem 8 42) → 8; read-u64 at 8 → 42.
;; Expected (VSv1): setBigUint64(offset, BigInt(value), true), returns 8
;;   (1b37d45e:src/vs/runtime.js:2573, :2670); value coerced via BigInt.
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-08-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest write-u64-returns-8
  (testing "write returns the byte count 8 and the value coerces via BigInt"
    (is (= 8 (wasm-memory-write-u64 mem 8 42)))
    (is (= 42N (wasm-memory-read-u64 mem 8))))
  (testing "a Long argument is accepted (BigInt coercion)"
    (is (= 8 (wasm-memory-write-u64 mem 8 (long 42))))
    (is (= 42N (wasm-memory-read-u64 mem 8)))))
