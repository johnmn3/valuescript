;; CC-MISC-09 — `yield` returns its argument (stub contract).
;;
;; Severity: missing (gap doc §12-E).
;; Steps: (yield 42) → 42; (yield nil) → nil.
;; Expected (VSv1): (v) => v stub — inside a spawn/future body, the value becomes the
;;   deref result; post-yield continuation not supported
;;   (1b37d45e:src/vs/runtime.js:6185).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `yield`.
(ns cc-misc-09-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest yield-is-identity
  (testing "(yield 42) is 42"
    (is (= 42 (yield 42))))
  (testing "(yield nil) is nil"
    (is (nil? (yield nil)))))
