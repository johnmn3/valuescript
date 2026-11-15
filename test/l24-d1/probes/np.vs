;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: np = fix-min9's pin (vs/test/vs/nameset_frame_store_custody_test.vs) as a program, its two shapes without
;; clojure.test. The ledger's GREEN line is the expectation; the slot print (offset when -1/0, else the name) is
;; reconstructed to match its red line `slots -1 def-0 6707666 -1`.
;; expect: count 8 · has true true true · slots def-1 def-0 def-3 def-2 · nsc true true true false
(ns np (:require [vs.analyzer-scope :as asc]))
(defn slot [s i] (let [o (frame-slot-offset s i)] (if (or (= o -1) (= o 0)) o (frame-slot-string s i))))
(let [s (loop [i 0 s 0] (if (< i 8) (recur (+ i 1) (asc/-nameset-add s (str "def-" i))) s))]
  (println "count" (frame-slot-int s 0))
  (println "has" (asc/-nameset-has? s "def-0") (asc/-nameset-has? s "def-3") (asc/-nameset-has? s "def-7"))
  (println "slots" (slot s 1) (slot s 2) (slot s 3) (slot s 4)))
(let [nsc (asc/nsc-new nil)]
  (doseq [i (range 40)] (asc/nsc-add-def! nsc (str "def-" i)))
  (asc/nsc-add-def! nsc "a-much-longer-present-name-for-the-probe")
  (println "nsc" (asc/nsc-defs-has? nsc "def-0") (asc/nsc-defs-has? nsc "def-39")
           (asc/nsc-defs-has? nsc "a-much-longer-present-name-for-the-probe") (asc/nsc-defs-has? nsc "absent-name")))
