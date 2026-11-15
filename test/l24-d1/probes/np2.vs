;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: np2 = the cross-form pin (vs/test/vs/nameset_cross_form_custody_test.vs) as a program: the nsc var-held, each
;; add in its OWN top-level form, 300-string churn between. Expectation = the ledger's GREEN line (3:07 PM, fbc66296).
;; expect: after-1 true · after-2 true true · after-churn true true 300 · after-3 true true true
(ns np2 (:require [vs.analyzer-scope :as asc]))
(def nsc (asc/nsc-new nil))
(asc/nsc-add-def! nsc "alpha")
(println "after-1" (asc/nsc-defs-has? nsc "alpha"))
(asc/nsc-add-def! nsc "beta")
(println "after-2" (asc/nsc-defs-has? nsc "alpha") (asc/nsc-defs-has? nsc "beta"))
(def churn (loop [i 0 v []] (if (< i 300) (recur (+ i 1) (conj v (str "x" i))) v)))
(println "after-churn" (asc/nsc-defs-has? nsc "alpha") (asc/nsc-defs-has? nsc "beta") (count churn))
(asc/nsc-add-def! nsc "gamma")
(println "after-3" (asc/nsc-defs-has? nsc "alpha") (asc/nsc-defs-has? nsc "beta") (asc/nsc-defs-has? nsc "gamma"))
