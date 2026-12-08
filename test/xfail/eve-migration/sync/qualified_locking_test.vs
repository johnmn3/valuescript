;; gaps: EM4-H3 · constraints: EM4 held half H3
;; qualified_locking_test.vs — EM4 held half, H3 (2026-10-20 ET): `clojure.core/locking` (what a syntax-quoted macro
;; writes — eve.host's core/clojure adapter on VS) is locking, as the bare name is. Red-first: on the committed
;; builder the qualified head is a call of an unbound fn — `RUN-TRIP … locking` (analyzer.vs java-sync-form? took a
;; bare head only). VS's locking is its body with a try (one thread: java-sync-form's note); the monitor across mesh
;; workers is eve.host's on VS (eve's adapters/core/vs).
;; JVM Clojure 1.12: every assertion passes.
(ns em4.qualified-locking-lib)
(defmacro with-lock [o & body] `(locking ~o ~@body))

(ns em4.qualified-locking-test
  (:require [clojure.test :refer [deftest is testing]]
            [em4.qualified-locking-lib :refer [with-lock]]))

(deftest clojure-core-locking-is-locking
  (let [o (atom 0)]
    (is (= 3 (clojure.core/locking o (+ 1 2))))
    (is (= 3 (with-lock o (+ 1 2))) "a syntax-quoted `locking")
    (is (= :inner (with-lock o (with-lock o :inner))) "re-entered")
    (is (= :caught (try (with-lock o (throw (ex-info "x" {}))) (catch :default _ :caught))))
    (is (nil? (clojure.core/monitor-enter o)))
    (is (nil? (clojure.core/monitor-exit o)))))
