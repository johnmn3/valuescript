;; CC-MEM-04 — `wasm-memory-read-u16` / `wasm-memory-write-u16` little-endian.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: write 0x1234 at offset 0 → read-u16 → 0x1234; read-u8 at 0 → 0x34,
;;   at 1 → 0x12 (LE byte order); write returns 2.
;; Expected (VSv1): getUint16(...,true) (1b37d45e:src/vs/runtime.js:2544, :2668).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-04-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest u16-little-endian
  (testing "write returns 2; value round-trips"
    (is (= 2 (wasm-memory-write-u16 mem 0 0x1234)))
    (is (= 0x1234 (wasm-memory-read-u16 mem 0))))
  (testing "LE byte order is observable through the u8 view"
    (wasm-memory-write-u16 mem 0 0x1234)
    (is (= 0x34 (wasm-memory-read-u8 mem 0)))
    (is (= 0x12 (wasm-memory-read-u8 mem 1)))))
