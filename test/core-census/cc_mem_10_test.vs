;; CC-MEM-10 — `wasm-memory-write-u16` masks to 16 bits.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: write 0x1FFFF → read-u16 returns 0xFFFF; write returns 2.
;; Expected (VSv1): `(value|0) & 0xffff` coercion
;;   (1b37d45e:src/vs/runtime.js `_wasmMemoryWriteU16`).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-10-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest write-u16-masks-to-16-bits
  (testing "write returns 2; the value is masked to 16 bits"
    (is (= 2 (wasm-memory-write-u16 mem 0 0x1FFFF)))
    (is (= 0xFFFF (wasm-memory-read-u16 mem 0)))))
