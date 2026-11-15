;; CC-MEM-07 — `wasm-memory-read-s64` signed 64-bit.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: write -1 → read returns -1; write -9223372036854775808 → read returns it
;;   exactly; write returns 8.
;; Expected (VSv1): getBigInt64(...,true) (1b37d45e:src/vs/runtime.js:2553, :2671).
;;   Range pinned, not exact value type (see CC-MEM-06).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-07-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest s64-signed-range
  (testing "write returns 8; -1 round-trips"
    (is (= 8 (wasm-memory-write-s64 mem 0 -1)))
    (is (= -1N (wasm-memory-read-s64 mem 0))))
  (testing "i64-min round-trips exactly"
    (wasm-memory-write-s64 mem 0 -9223372036854775808N)
    (is (= -9223372036854775808N (wasm-memory-read-s64 mem 0)))))
