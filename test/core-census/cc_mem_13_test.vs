;; CC-MEM-13 — unaligned narrow access.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: write-u16 at odd offset 1, write-u64 at offset 3; read back both.
;; Expected (VSv1): DataView allows unaligned access — no alignment trap, values exact
;;   (unlike typed-array views).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for the narrow names.
(ns cc-mem-13-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest unaligned-narrow-access
  (testing "u16 at odd offset 1 round-trips with no alignment trap"
    (is (= 2 (wasm-memory-write-u16 mem 1 0x1234)))
    (is (= 0x1234 (wasm-memory-read-u16 mem 1))))
  (testing "u64 at offset 3 round-trips with no alignment trap"
    (is (= 8 (wasm-memory-write-u64 mem 3 0x0102030405060708N)))
    (is (= 0x0102030405060708N (wasm-memory-read-u64 mem 3)))))
