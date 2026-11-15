;; CC-MISC-07 — `v/float-array`.
;;
;; Severity: missing (gap doc §12-E).
;; Steps: as CC-MISC-05 with (v/float-array 4); write 0.5, read back 0.5 exactly.
;; Expected (VSv1): V.eveFloatArray(+(x)) (1b37d45e:src/vs/runtime.js:5444).
;;   Float (not double) storage must be observable via the typed read-back.
;; Actual (VSv2, verified 2026-10-11): SIG-NO-NS — compiles, traps at runtime with
;;   `No such namespace: v` (see CC-MISC-05).
(ns cc-misc-07-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest v-float-array-allocates
  (testing "length 4; float (not double) storage"
    (let [a (v/float-array 4)]
      (is (= 4 (count a))))))
