;; CC-MEM-12 — narrow ops compose with the surviving wide ops.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: (wasm-memory-write-u32 mem 0 0xAABBCCDD) (surviving wide op), then
;;   (wasm-memory-read-u8 mem 0) → 0xDD, (wasm-memory-read-u8 mem 3) → 0xAA;
;;   then (wasm-memory-write-u8 mem 1 0x11) and re-read-u32 → 0xAABB11DD.
;; Expected: follows from VSv1 DataView semantics — narrow and wide ops share one
;;   address space with consistent LE layout.
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for the narrow names; the wide
;;   ops resolve in user code today (verified: (wasm-memory-write-u32 …) compiles).
(ns cc-mem-12-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest narrow-and-wide-share-one-address-space
  (testing "narrow reads see a wide write's LE bytes"
    (wasm-memory-write-u32 mem 0 0xAABBCCDD)
    (is (= 0xDD (wasm-memory-read-u8 mem 0)))
    (is (= 0xAA (wasm-memory-read-u8 mem 3))))
  (testing "a narrow write is visible to a wide read"
    (wasm-memory-write-u32 mem 0 0xAABBCCDD)
    (wasm-memory-write-u8 mem 1 0x11)
    (is (= 0xAABB11DD (wasm-memory-read-u32 mem 0)))))
