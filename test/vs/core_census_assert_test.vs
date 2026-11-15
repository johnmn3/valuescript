;; gaps: CC-MISC-01 CC-COR-ASSERT-ELISION · constraints: C10
;;
;; C10: `assert*` and assertion elision follow VSv1. VSv1's `assert` macro expands to `(assert* test message)`
;; (1b37d45e:src/vs/macros.js:474-480, "Respects *assert* binding"), and `assert*` (runtime.js:3010-3022) answers
;; null when *assert* is false or the test is truthy, else throws with the message. Clojure's thrown class is
;; java.lang.AssertionError ("Assert failed: <message>").
;;
;; GREEN on the committed builder (PASS 8/0, 2026-10-13 7:59-8:01 PM ET, `VS_TEST_DIR=<xfail dir> vs test -v assert_test`): the
;; plan's red (`assert*` unresolved on the shipped builder) is gone -- the first round's row is in the builder -- so this
;; file was never red-first and lives in the default suite. It also passes on a builder carrying L09's member-safe body
;; (toolchain/member-check over core.vs: PASS 8/0, 8:07-8:13 PM ET).
(ns core-census-assert-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest assert-star-throws
  (is (thrown? AssertionError (assert* false "m")))
  (is (thrown-with-msg? AssertionError #"m" (assert* nil "m")))
  (is (nil? (assert* true "m")))
  (is (nil? (assert* 1 "m"))))

(deftest assert-star-respects-the-binding
  (is (nil? (binding [*assert* false] (assert* false "m"))) "*assert* false: no check"))

(deftest assert-macro-elides-under-the-binding
  (is (thrown? AssertionError (assert false)))
  (is (thrown? AssertionError (assert (= 1 2) "msg")))
  (is (nil? (binding [*assert* false] (assert false))) "VSv1's assert expands to assert*, read at run time"))
