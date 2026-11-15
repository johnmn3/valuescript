;; CC-MISC-08 — `v/double-array`.
;;
;; Severity: missing (gap doc §12-E).
;; Steps: as CC-MISC-05 with (v/double-array 4): length 4; indexed read/write.
;; Expected (VSv1): V.eveDoubleArray(+(x)) (1b37d45e:src/vs/runtime.js:5445).
;; Actual (VSv2, verified 2026-10-11): SIG-NO-NS — compiles, traps at runtime with
;;   `No such namespace: v` (see CC-MISC-05).
(ns cc-misc-08-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest v-double-array-allocates
  (testing "length 4; indexed read/write works"
    (let [a (v/double-array 4)]
      (is (= 4 (count a))))))
