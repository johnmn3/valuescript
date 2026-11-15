;; CC-MEM-11 — `wasm-memory-write-s16` sign-extends the coercion.
;;
;; Severity: missing (gap doc §12-D).
;; Setup: as CC-MEM-02 (F-WASM-MEM).
;; Steps: write 0xFFFF → read-s16 returns -1; write returns 2.
;; Expected (VSv1): `(value|0)<<16>>16` coercion
;;   (1b37d45e:src/vs/runtime.js `_wasmMemoryWriteS16`).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for both names.
(ns cc-mem-11-test
  (:require [clojure.test :refer [deftest is testing]]))

(def mem nil) ; F-WASM-MEM placeholder — see CC-MEM-02

(deftest write-s16-sign-extends
  (testing "write returns 2; 0xFFFF coerces to -1"
    (is (= 2 (wasm-memory-write-s16 mem 0 0xFFFF)))
    (is (= -1 (wasm-memory-read-s16 mem 0)))))
