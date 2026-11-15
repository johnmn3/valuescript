(ns jit-varcall-test
  "A call through a defn's var at four or more args — `((var g) 1 2 3 4)`,
   `(apply (var g) [1 2 3 4])` — must reach the def's packed entry, exactly as
   the plain call `(g 1 2 3 4)` does. Regression for UP1 c0352/c0353/c0354
   (a macro's expander fn applied as `(apply (var mq) [form env & args])`):
   on main 13c7e845e58 every shape below with a single-fixed-arity defn threw
   \"Wrong number of args (4) passed to a fn\" — $sv_callv's by-name rewrite
   asks $sv_varnm for an arity row (fa:/fw:/va:), and those rows are written
   only by $masplit, for split (multi-arity) and variadic defs; a single
   fixed-arity defn holds none, so the call fell to the apply pack and
   $calln's name-leaf arm. $sv_varnm now also takes the name's fn: mark
   ($fn_mark sets it for every IRFn-init def) as the defn evidence; vd:/rd:/rp:
   still force the call through the var's value. The multi-arity row is a
   control: it passed before the fix and must keep passing. A variadic
   var-call is deliberately NOT asserted here: it passes in a plain unit
   (probe-gvunit.vs, banked with the lane's data) but throws 2 in a unit
   that also carries deftest forms — a separate observed defect, not
   this item."
  (:require [clojure.test :refer [deftest is]]))

(defn g4 [a b c d] [a b c d])
(defn g5 [a b c d e] [a b c d e])
(defn gm ([a] [:one a]) ([a b c d] [:four a b c d]))

(defmacro mq1 [a b] (list (quote quote) [&form a b]))

(deftest var-call-of-single-arity-defn-at-four-args
  (is (= [1 2 3 4] ((var g4) 1 2 3 4)))
  (is (= [1 2 3 4] (apply (var g4) [1 2 3 4]))))

(deftest var-call-of-single-arity-defn-at-five-args
  (is (= [1 2 3 4 5] ((var g5) 1 2 3 4 5)))
  (is (= [1 2 3 4 5] (apply (var g5) [1 2 3 4 5]))))

(deftest expander-fn-applicable-through-its-var
  ;; the c0352 shape verbatim: form, env, then the macro's own args
  (is (= (quote (quote [(mq1 1 2) 1 2]))
         (apply (var mq1) [(quote (mq1 1 2)) nil 1 2]))))

(deftest var-call-controls
  (is (= [:four 1 2 3 4] ((var gm) 1 2 3 4)))
  (is (= [1 2 3 4] (g4 1 2 3 4))))
