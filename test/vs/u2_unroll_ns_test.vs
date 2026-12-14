(ns u2-unroll-ns-test
  "THE SESSION's re-index of a macro's unroll (boot.vs ses_unit, program_runtime.vs defindex) starts from the request's
   current namespace, not \"user\" (C's ruling, 2026-12-12 11:20 PM ET, out/u2.md). In a non-user namespace a defn a
   macro writes is keyed where the analyzer defines it: written twice, it reads DEFINED TWICE, so a caller compiled
   between the two definitions calls through the var and sees the second, as Clojure does."
  (:require [clojure.test :refer [deftest is]]))

(defmacro mk-ver [n v] `(defn ~n [] ~v))

(mk-ver ver 1)
(defn call-ver [] (ver))
(mk-ver ver 2)

(mk-ver once 7)
(defn call-once [] (once))

(deftest a-macro-written-defn-in-a-non-user-ns
  (is (= "u2-unroll-ns-test" (str (ns-name *ns*))))
  (is (= 7 (once)))
  (is (= 7 (call-once))))

(deftest a-macro-written-redefinition-reaches-an-earlier-caller
  (is (= 2 (ver)))
  (is (= 2 (call-ver))))
