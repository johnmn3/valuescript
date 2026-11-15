;; CC-MEM-09 — `wasm-memory-write-s64` returns 8.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: (wasm-memory-write-s64 mem 16 -42) → 8; read-s64 at 16 → -42.
;; Expected (VSv1): setBigInt64, returns 8 (1b37d45e:src/vs/runtime.js:2671).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-09-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest write-s64-returns-8
  (testing "write returns 8; signed value round-trips"
    (is (= 8 (wasm-memory-write-s64 mem 16 -42)))
    (is (= -42N (wasm-memory-read-s64 mem 16)))))
