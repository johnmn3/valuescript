;; gaps: CC-MISC-02 · constraints: C11
;;
;; CC-MISC-02 — `array` builds an array from varargs.
;;
;; Severity: missing (gap doc §12-E).
;; Steps: (array 1 2 3) -> an array (not a VSv2 vector) with elements [1 2 3]; (array) -> an empty array.
;; Expected (VSv1): (...xs) => xs — complements into-array (takes a collection); use when an array (not an Eve vector)
;; is specifically needed (1b37d45e:src/vs/runtime.js:5423).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `array`.
;;
;; Where this file lives: test-xfail/core-census (L09's home for its red files) since 2026-10-13 (L15 round 3, the
;; coordinator's must-fix 5: it is L09 C11's contract file; round 2 had respelled it to alength/aget, which retired an
;; assertion of another work's file, master plan §2 rule 8).
;;
;; Respelled by L09 (2026-10-14, the hand-off in: "C11 decides
;; what an array IS and how a program asks for it"). VSv1's assertion was `(instance? js/Array a)`; `js/Array` is no
;; runtime arm (L15 C1: the file is refused at compile, `Unable to resolve symbol: js/Array in this context`), and the
;; one arm that names the class, js/Array.isArray, answers a class code abi.md documents, not a boolean. The contract the
;; assertion carried is "an array object, not a persistent vector": in VSv2's vocabulary (clojure.core's, fin_u7_arrays_test)
;; the array's class is "[Ljava.lang.Object;" and it is no `vector?`. Both are asserted here; the elements and the length
;; are read through the array API (alength, aget, count, vec), as VSv1's `xs` was read.
;;
;; GREEN as soon as a builder carries core.vs's `array` row (the committed builder's first-round row answers a vector and
;; is walled at form 8, `array`); it then moves to vs/test/vs. It stays here until such a builder exists (master plan §2
;; rule 5). C11's eventually-linear representation is STOPPED (work doc §6, L09 unit 2); this file asserts only what
;; holds on the Object array `array` answers today and on the eventually-linear array when it lands.
(ns cc-misc-02-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest array-builds-an-array
  (testing "(array 1 2 3) is an array of [1 2 3], not a persistent vector"
    (let [a (array 1 2 3)]
      (is (= "[Ljava.lang.Object;" (.getName (class a))) "an array object")
      (is (not (vector? a)) "not a VSv2 vector")
      (is (= 3 (alength a)))
      (is (= [1 2 3] (vec a)))
      (is (= [1 2 3] (mapv #(aget a %) (range 3))))))
  (testing "(array) is an empty array"
    (let [a (array)]
      (is (= "[Ljava.lang.Object;" (.getName (class a))))
      (is (= 0 (alength a)))
      (is (= 0 (count a))))))
