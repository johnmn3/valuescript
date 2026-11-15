;; CC-AUTO-02 — `auto>` thread-first variant.
;;
;; Severity: missing (gap doc §12-F).
;; Steps: (auto> 5 (inc) (str)) → "6"; mixed transducible and plain steps.
;; Expected (VSv1): threads into first position for non-transducible forms
;;   (1b37d45e:src/vs/macros.js:1612, :2230).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `auto>`.
(ns cc-auto-02-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto>-thread-first
  (testing "threads into first position"
    (is (= "6" (auto> 5 (inc) (str)))))
  (testing "mixed transducible and plain steps"
    (is (= [2 3] (auto> [1 2] (map inc) (vec))))))
