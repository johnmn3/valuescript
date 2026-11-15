(ns jit-nested-redef-test
  "A defn in a let's body that redefines a name must replace the earlier def
   for every call that runs after it — the same flip a top-level
   redefinition performs (jit_redef_reads_test.vs). Regression for the UP1
   §5.2 nest1 item: on main 13c7e845e58 the two let rows below answer with
   the FIRST def — [1] / [1 2] where Clojure answers [1 1] / [2 1].
   Diagnosis (program_runtime.vs): the redefinition marks (rs:/rp:, hence
   rd:) are counted by $premark / the reader-form def-index over TOP-LEVEL
   defs only (top-level IRDo children included); a def in a let's body is
   never counted, takes no rd: mark, and its hoisted program def loses the
   name to the first def at the link. Controls that pass on main today: a
   def placed directly in a fn body (a frame def — it takes the var
   channel by its nature and flips), and a nested def defined once. The
   two let rows FAIL on main 13c7e845e58 by design — they pin the
   semantics the def-index descent fix must produce."
  (:require [clojure.test :refer [deftest is]]))

(deftest nested-multi-arity-redef-flips
  (let [r (let []
            (defn rm ([a] [a]) ([a b] [a b]))
            (defn rm ([a] [a a]) ([a b] [b a]))
            [(rm 1) (rm 1 2)])]
    (is (= [[1 1] [2 1]] r))))

(deftest nested-single-arity-redef-flips
  (let [r (let []
            (defn s2 [x] [x])
            (defn s2 [x] [x x x])
            (s2 1))]
    (is (= [1 1 1] r))))

(deftest defn-inside-defn-body-redef-flips
  (let [outer (fn []
                (defn inner [] :first)
                (defn inner [] :second)
                (inner))]
    (is (= :second (outer)))))

(deftest nested-single-def-control
  (let [r (let []
            (defn sm ([a] [:one a]) ([a b] [:two a b]))
            [(sm 7) (sm 7 8)])]
    (is (= [[:one 7] [:two 7 8]] r))))
