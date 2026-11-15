;; W5 G6, the scalar boundary: i64 and f32 parameters and results through THE LINK's adapter, against
;; vs/test/vs/wasm/vectors/wide.wasm (no :bind: every export and the global bound). A Long crosses exactly at each
;; tier — an INT32 in i32 range, an unmarked FLOAT64 up to 2^53, a FLOAT64 marked LONG past it — through the
;; unbox-i64 / box-i64 helpers boot.vs lk_fhelpers appends (program_runtime.vs mk_lng's three tiers;
;; docs/vs-wasm-interop/revive-2026-10-04.md Still open 2).
;;
;; It needs a builder whose boot carries those helpers: MEASURED 2026-10-19 on builder 402e8d78 (landing 2b15c464),
;; whose adapter took an i64 argument through f64 and wrapped an i64 result to 32 bits: 4 passed, 11 failed —
;; (wd/big) -1294967296, (wd/huge) 1, (wd/g64) 0, (wd/add64 3000000000 6000000000) 410065408.
(ns wasm-interop-i64-test
  (:require [clojure.test :refer [deftest is testing]])
  (:require-wasm [fixture.wide :as wd :from "wasm/vectors/wide.wasm"]))

(deftest i64-results
  (testing "past i32 and past 2^53: the exact Long"
    (is (= 3000000000 (wd/big)))
    (is (= 9007199254740993 (wd/huge)))
    (is (not= 9007199254740992 (wd/huge)))   ;; not its nearest double
    (is (= "9007199254740993" (str (wd/huge))))
    (is (= 9223372036854775807 (wd/max64))))
  (testing "an exported i64 global, through its getter"
    (is (= 4294967296 (wd/g64)))))

(deftest i64-params
  (testing "a Long in, the same Long out, at each tier"
    (is (= 5 (wd/id64 5)))
    (is (= -5 (wd/id64 -5)))
    (is (= 3000000000 (wd/id64 3000000000)))
    (is (= 9007199254740993 (wd/id64 9007199254740993)))
    (is (= -9007199254740993 (wd/neg64 9007199254740993)))
    (is (= 9223372036854775807 (wd/id64 9223372036854775807))))
  (testing "the module's arithmetic over two Longs"
    (is (= 9000000000 (wd/add64 3000000000 6000000000)))
    (is (= 9007199254740993 (wd/add64 9007199254740992 1)))))

(deftest f32-across
  (testing "an f32 argument demoted, its result promoted"
    (is (= 1.25 (wd/half32 2.5)))))
