;; CC-MEM-03 — `wasm-memory-read-s8` / `wasm-memory-write-s8` sign handling.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: write -1 → read returns -1; write 128 → read returns -128 (sign extension);
;;   write returns 1.
;; Expected (VSv1): getInt8/setInt8 (1b37d45e:src/vs/runtime.js:2541, :2667);
;;   `(value|0)<<24>>24` coercion.
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-03-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest s8-sign-handling
  (testing "write returns 1; -1 round-trips"
    (is (= 1 (wasm-memory-write-s8 mem 0 -1)))
    (is (= -1 (wasm-memory-read-s8 mem 0))))
  (testing "128 sign-extends to -128"
    (wasm-memory-write-s8 mem 0 128)
    (is (= -128 (wasm-memory-read-s8 mem 0)))))
