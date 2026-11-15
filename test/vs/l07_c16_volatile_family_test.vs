(ns l07-c16-volatile-family-test
  "L07 C16 (the builder's volatile family) -- vs.core/volatile!, vreset!, vswap! are the program rows': the kernel
   VOLATILE block, which `deref` and `volatile?` read. The pair leg kept a JS-object cell family (`js-obj` with
   `_volatile` / `_val`, read back only by `deref-volatile`) that no program could deref; it is deleted, not mirrored.

   NOT asserted: that (fn? vs.core/swap!-async) and (fn? vs.core/deref-volatile) are false, as the plan's C16 had it.
   MEASURED 2026-10-13 on the committed builder: (fn? vs.core/this-does-not-exist) answers TRUE -- a name no member serves
   is read as a fn value by name -- so `fn?` cannot tell a deleted defn from a present one. The deletion of the shadowed
   defns is the plan's source gate line (grep -c '^(defn -swap-loop!\\|^(defn swap!-async\\|...' core.vs = 0); what a
   program CAN see of it is this file: on the builder with the js-obj family the wrapper trips at vs.core/js-obj.
   Plan: the L07 plan C16 (gap ATOM-06)."
  (:require [clojure.test :refer [deftest testing is]]))

;; a direct (vs.core/volatile! x) call in a let/fn body is rewritten to the prog row by the analyzer; through a defn
;; wrapper it reaches the vs.core defn itself
(defn pair-volatile! [x] (vs.core/volatile! x))
(defn pair-vreset! [v x] (vs.core/vreset! v x))
(defn pair-vswap! [v f] (vs.core/vswap! v f))

(deftest the-builders-volatile-family-is-the-rows
  (let [v (pair-volatile! 5)
        r (pair-vreset! v 7)
        s (pair-vswap! v inc)]
    (is (= [true 7 8 8] [(volatile? v) r s @v]))))
