;; CC-MEM-05 — `wasm-memory-read-s16` / `wasm-memory-write-s16` sign handling.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: write -2 → read returns -2; write 0x8000 → read returns -32768;
;;   write returns 2.
;; Expected (VSv1): getInt16(...,true) (1b37d45e:src/vs/runtime.js:2547, :2669).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-05-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest s16-sign-handling
  (testing "write returns 2; -2 round-trips"
    (is (= 2 (wasm-memory-write-s16 mem 0 -2)))
    (is (= -2 (wasm-memory-read-s16 mem 0))))
  (testing "0x8000 sign-extends to -32768"
    (wasm-memory-write-s16 mem 0 0x8000)
    (is (= -32768 (wasm-memory-read-s16 mem 0)))))
