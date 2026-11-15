;; CC-MEM-02 — `wasm-memory-read-u8` / `wasm-memory-write-u8` round-trip.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: a wasm memory object (from the test harness's linked module) with known contents.
;; Steps: (wasm-memory-write-u8 mem 0 255) → 1; (wasm-memory-read-u8 mem 0) → 255;
;;   write 0x1FF → reads back 255 (low-byte mask).
;; Expected (VSv1): DataView.getUint8/setUint8; write returns 1
;;   (1b37d45e:src/vs/runtime.js:2538, :2559, :2659, :2666).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
;; F-WASM-MEM: the memory fixture. The narrow names wall at compile today, so `mem`
;;   never runs; when the ops land, coordinate with the host-interop plan's canonical
;;   memory fixture (plan §Fixtures: do not duplicate it here).
(ns cc-mem-02-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — replaced by the harness memory when the ops land

(deftest u8-round-trip
  (testing "write returns the byte count 1"
    (is (= 1 (wasm-memory-write-u8 mem 0 255))))
  (testing "read returns the unsigned byte 0–255"
    (wasm-memory-write-u8 mem 0 255)
    (is (= 255 (wasm-memory-read-u8 mem 0))))
  (testing "writes mask to the low 8 bits"
    (wasm-memory-write-u8 mem 0 0x1FF)
    (is (= 255 (wasm-memory-read-u8 mem 0)))))
