;; work: L15 host-interop · constraint: C14, #inst half
;; Clojure citation: the #inst reader literal is a java.util.Date; (.getTime #inst "...") answers its epoch millis.
;; This file's ONLY Date spelling is the literal -- no `java.util.Date.` token anywhere in it -- so the launcher's
;; java_scan must compose the java.util.Date shim from the literal alone (vs-wasm-leg java_scan: `#inst` -> F java.util.Date).
;; Before (8f9b319, R10): `No matching field found: getTime for class java.util.Date`.
(ns hi-inst-literal-test
  "L15 C14: a program whose only Date spelling is #inst gets the shim composed."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c14-inst-literal-composes-the-date-shim
  (testing "the literal answers the Date methods"
    (is (= 1791676800000 (.getTime #inst "2026-10-11T00:00:00.000-00:00")))
    (let [n (:name (class #inst "2026-10-11T00:00:00.000-00:00"))]
      ;; the class name is compared by its last segment: spelling the whole dotted name in a string would itself
      ;; make the launcher compose the shim (java_scan reads a fully-qualified token in a string), so the test
      ;; would not measure the literal alone
      (is (= "Date" (subs n (- (count n) 4)))))))
