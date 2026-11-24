;; vs-test-timeout: 600
(ns eve-host-macro-route-test
  (:require [clojure.test :refer [deftest is testing]]
            [eve.host :as eh]))

;; Eve's VS host adapter (vendor/eve/adapters/core/vs/src/eve/host.vs): its `(defcore)` is a macro that writes macros,
;; and every name it writes expands to clojure.core's own call. This file uses those written macros from ANOTHER
;; namespace, so it compiles through THE MACRO ROUTE (the session) with eve served as records.
;; Expected values are JVM Clojure 1.12.0's for the same calls spelled clojure.core/… — MEASURED 2026-11-22 21:40 ET
;; (clojure-1.12.0.jar, `java clojure.main -e`): `EH1 2 [1 9 3] 7 :x true 3`; the same probe
;; (specs/sister/probes/eh1.vs) printed that line under `bin/vs run` on CP17 (pair 9556c54e, its landing's records
;; 28dc8f141f, dev image 9556c54e4560cc06-366658fcb03191dd), rc 0, 3 min 4 s wall on a loaded 4-core box.

(deftest defcore-written-macros-are-clojure-core
  (let [a (eh/int-array [1 2 3])
        v (eh/volatile! 5)
        at (atom 0)]
    (eh/aset a 1 9)
    (eh/vswap! v + 2)
    (eh/reset! at :x)
    (is (= 2 (eh/unsigned-bit-shift-right 131072 16)))
    (is (= [1 9 3] (vec a)))
    (is (= 3 (eh/alength a)))
    (is (= 7 @v))
    (is (= :x @at))
    (is (true? (eh/compare-and-set! at :x :y)))
    (is (= :y @at))))

(deftest locking-is-reentrant-and-returns-its-body
  (let [a (eh/int-array [1 2 3])]
    (is (= 3 (eh/locking a (eh/alength a))))
    (testing "the owner takes its own lock again (Clojure's monitor is re-entrant)"
      (is (= :inner (eh/locking a (eh/locking a :inner)))))))
