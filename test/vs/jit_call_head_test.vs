(ns vs.jit-backend-call-head-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]])
  (:refer-clojure :exclude [aget]))

;; L12 C3 (JIT-04) — a non-callable value in call position throws Clojure's error on every leg.
;;
;; Plan: the L12 plan C3. Clojure: `(1 2)` -> ClassCastException ("class
;; java.lang.Long cannot be cast to class clojure.lang.IFn"); `((identity 1) 2)` the same at run time. `(nil 1)` is
;; refused by Clojure's COMPILER ("Can't call nil"), so it cannot be a form of this file: the plan's separate gate line
;; compiles a one-form file `(nil 1)` and expects a compile-time error naming "Can't call nil"
;; (probe-call-head-nil.sh in this directory).
;;
;; `eval` is not available in the language, so the plan's `(eval '(1 2))` assertion has no form here.
;;
;; MEASURED on the landed builder (integration 49be59d30, 2026-10-13 8:20 PM ET): `VS_TEST_DIR=test/xfail/jit-backend vs test
;; call_head` -> `VS-TEST: files=1 pass=1 fail=0 walled=0`; the `-e` leg `vs -e '(1 2)'` -> `RUN-TRIP form 0 throw
;; {:vs-type "java.lang.ClassCastException", :message "1"}` rc=1. The audit's file probe (`(try (1 2) ...)` answered `1`) does
;; not reproduce, so the literal and computed halves of C3 are a regression guard here, in vs/test/vs (not red by design);
;; the `(nil 1)` compile refusal is the red half: vs/test-xfail/jit-backend/probe-call-head-nil.sh.

(deftest computed-head-throws
  (testing "a head computed at run time that is not callable"
    (is (thrown? ClassCastException ((identity 1) 2)))
    (is (thrown? ClassCastException ((identity "s") 2)))
    (is (= :cce (try ((identity 1) 2) (catch ClassCastException e :cce))))))

(deftest literal-head-throws
  (testing "a literal in call position"
    (is (= :cce (try (1 2) (catch ClassCastException e :cce))))
    (is (= :cce (try ("s" 2) (catch ClassCastException e :cce))))
    (is (= :cce (try (1.5 2) (catch ClassCastException e :cce))))
    (is (thrown? ClassCastException (1 2)))))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-call-head-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
