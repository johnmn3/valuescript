(ns jit-variadic-reach-test
  "NF1 - Variadic arm reachability for argc != fixed-param count (NEW-FINDING probe).

   The plan claimed (INFERRED/NEW): wmulti-emit-arm (vs/src/vs/jit/runtime_abi.vs:1083)
   matches ONLY argc == pc per arm and ends in unreachable, and 'no rest-packing
   at the wmulti call boundary was found' -- so for (defn f ([x & xs] ..) ([x y] ..))
   the calls (f 1) and (f 1 2 3) would match no arm (pcs 2,2) and trap. The plan's
   probe: (defn vf ([x & xs] (count xs))) (vf 1 2 3) -- expected 2, predicted trap.

   UNEXPECTED PASS -- INVESTIGATION (2026-10-11): the finding is WRONG. The
   variadic arm is reachable for every argc >= its fixed count, with correct
   rest packing. The plan missed the CALL-SITE rest packing: jit_wasm.vs:8407
   ('f1 $va_call packs its rest before stage 4') / :8447 (vec_conj_off per
   argument, 'the rep THE LINK's own rest packing builds'). The caller packs
   extra args into the rest seq and calls with argc == pc, so the dispatch
   never sees the unpacked argc. Measured on the current frame:
     (defn vf ([x & xs] (count xs))): (vf 1 2 3)->2, (vf 1)->0, (vf 1 2)->1
     (defn f2 ([x & xs] xs) ([x y] :fixed)): (f2 1 2 3)->(2 3), (f2 1)->nil
     [L12 C8: that f2 is refused by JVM Clojure; the probe below uses ([] :none) ([x & xs] xs)]
   These probes PASS today and pin the reachability: a future change that
   breaks call-site packing must turn them red. (The (f2 1 2)->(2) case is the
   C2 same-count misdispatch, covered by test-xfail/kernel-layers/kl_c2_arity_dispatch_test.vs, which L01 relocated from jit_arity_dispatch_test.vs.)"
  (:require [clojure.test :refer [deftest is testing]]))

(defn nf1-vf ([x & xs] (count xs)))
;; L12 C8 (2026-10-14, contract correction): nf1-f2 was `([x & xs] xs) ([x y] :fixed)`, an arity set JVM Clojure 1.12.0
;; refuses at compile time ("Can't have fixed arity function with more params than variadic function", measured); a user
;; namespace refuses it the same way (the decision on C8), so that shape is a compile-refusal row of
;; vs/test-xfail/jit-backend/probe-arity-refusal.sh. NF1b's assertions (the rest seq's contents for a multi-arity fn) are
;; unchanged, on a set Clojure accepts: a fixed 0-arity beside the rest arm.
(defn nf1-f2 ([] :none) ([x & xs] xs))
(defn nf1-f3 ([x] :one) ([x y & ys] :v))

(deftest variadic-arm-takes-extra-args
  (testing "NF1 probe (plan): single-arity variadic fn takes argc above and below its pc"
    (is (= 2 (nf1-vf 1 2 3)) "variadic arm unreachable at argc=3")
    (is (= 0 (nf1-vf 1)) "variadic arm unreachable at argc=1 (xs=nil)")
    (is (= 1 (nf1-vf 1 2)) "variadic arm unreachable at argc=2")))

(deftest variadic-arm-rest-content
  (testing "NF1b: the packed rest seq has the right contents (multi-arity fn)"
    (is (= '(2 3) (nf1-f2 1 2 3)) "rest packing wrong at argc=3")
    (is (nil? (nf1-f2 1)) "rest should be nil at argc=1")))

(deftest variadic-arm-multi-arity-extra-args
  (testing "NF1c: multi-arity fn with a wider variadic arm dispatches extra args to it"
    (is (= :one (nf1-f3 1)) "1-arity broke")
    (is (= :v (nf1-f3 1 2 3)) "variadic arm unreachable at argc=3")))
