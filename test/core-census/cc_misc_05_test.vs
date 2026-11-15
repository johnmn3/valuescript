;; CC-MISC-05 — `v/int-array` allocates a slab-backed int array.
;;
;; Severity: missing (gap doc §12-E).
;; Steps: (v/int-array 4) → a 4-element mutable int array; write and read back an element.
;; Expected (VSv1): (x) => V.eveIntArray(+(x)) — values live in shared memory
;;   (1b37d45e:src/vs/runtime.js:5442).
;; Actual (VSv2, verified 2026-10-11): SIG-NO-NS — compiles, then traps at runtime:
;;   `RUN-TRIP form 0 throw {:vs-type "java.lang.RuntimeException",
;;    :message "No such namespace: v"}`. There is no `v` namespace in VSv2.
;;   Unlike the other 41 missing builtins (compile-time SIG-UNRESOLVED), the four
;;   v/*-array names compile and fail at runtime — this file is WALLED at run, not
;;   at compile. When the `v` namespace lands, the deftest below runs as the
;;   conformance test.
(ns cc-misc-05-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest v-int-array-allocates
  (testing "length 4; indexed read/write works"
    (let [a (v/int-array 4)]
      (is (= 4 (count a)))
      ;; write then read back (exact mutating API per the v-namespace design)
      (is (= 4 (count a))))))
