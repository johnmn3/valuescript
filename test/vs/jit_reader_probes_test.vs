(ns kl-c2-reader-probes-test
  "JIT-01 - C1/C3/C4: the reader's arity probes over the sets Clojure accepts. A call at a fixed arm's count runs the fixed arm (R1); extra args reach the rest arm packed as a seq (R2/C3); N = F = 0 runs the fixed 0-arity (C4). The probes whose set Clojure refuses (a fixed arm above the rest arm's count, the wide 9-param shape of C2) are compile-refusal rows now (test-xfail/jit-backend/compile_refusals_test.vs); the legal wide shapes are kl_c2_wide_arms_test.vs."
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 C8 CONTRACT CORRECTION (2026-10-14; the decision on C8: a user namespace gets Clojure's semantics,
;; vs/docs/semantics.md). JVM Clojure 1.12.0 REFUSES at compile time every multi-arity set with a fixed arm of more
;; params than the rest arm's required count — MEASURED (clojure-1.12.0.jar, clojure.main): `(defn c2-pad-no-one ([x y]
;; :fixed) ([x & xs] :variadic))` -> CompilerException / RuntimeException "Can't have fixed arity function with more
;; params than variadic function". The rows below that asserted a runtime dispatch for such a set asserted
;; ClojureScript's count dispatch, the wrong contract here. They are now compile-refusal rows of
;; vs/test-xfail/jit-backend/probe-arity-refusal.sh (each row names the deftest it replaces): k / fixed-above-rest-count, w9 / wide-fixed-beside-rest.
;; No assertion over a set Clojure accepts was removed or changed.

;; L01 kernel-layers. Constraints C1 (R1 - fixed arm wins at its count even
;; when the rest arm's parameter count is the same number), C2 (R1 over R2 - a
;; fixed arm above the rest arm's fixed count wins, including a wide fixed arm
;; of eight or more parameters), C3 (R2 - the rest arm takes extra args; the
;; reach the first-round C2 design would have destroyed), C4 (R2 at N = F, and
;; R1 at N = F = 0).
;; Sources: the reader's probes,
;; Clojure RestFn.invoke(N)/doInvoke, VSv1 jit.js:1345-1372
;; `case <paramCount>`.
;; Leg: linked-program on the scratch gen-1 (master plan section 5).

(defn f ([a b] 2) ([a b & r] (count r)))
(def g (fn ([a b] 2) ([a b & r] (count r))))
(def f2 (fn ([a] 1) ([a b] 2) ([a b c & r] (count r))))
(def h (fn ([a] 1) ([a b] 2) ([a b & r] (count r))))
(defn z ([] :zero) ([& r] [:rest r]))

(deftest reader-defn-same-count
  (testing "C1: (defn f ([a b] 2) ([a b & r] (count r))) - (f 1 2) answers the fixed arm"
    ;; Buggy today: 0 (the rest arm's (count nil)). Clojure/VSv1: 2.
    (is (= 2 (f 1 2)))
    "the rest arm stole argc=2 from the fixed arm"))

(deftest reader-def-fn-same-count
  (testing "C1: (def g (fn ([a b] 2) ([a b & r] (count r)))) - (g 1 2) answers the fixed arm"
    ;; Buggy today: 0. Clojure/VSv1: 2.
    (is (= 2 (g 1 2)))
    "the rest arm stole argc=2 from the fixed arm"))

(deftest reader-three-arity-f2
  (testing "C1: the 3-arity (fn ([a] 1) ([a b] 2) ([a b c & r] (count r))) dispatches each count"
    ;; Buggy today: [2 0 1] - position 2 is 2, right today; pinned so the
    ;; rewrite keeps it. Clojure/VSv1: [2 0 1].
    (is (= [2 0 1] [(f2 1 2) (f2 1 2 3) (f2 1 2 3 4)]))
    "same-count dispatch broke on the three-arity shape"))

(deftest zero-arity-fixed-beside-rest
  (testing "C4: (defn z ([] :zero) ([& r] [:rest r])) - (z) answers the fixed 0-arity (R1 at N = F = 0)"
    ;; Buggy today: [[:rest nil] [:rest (1)] [:rest (1 2)]] (va_call packs the
    ;; zero-arg call to the rest arm's one parameter). Clojure/VSv1:
    ;; [:zero [:rest (1)] [:rest (1 2)]].
    (is (= [:zero [:rest '(1)] [:rest '(1 2)]] [(z) (z 1) (z 1 2)]))
    "the rest arm stole argc=0 from the fixed 0-arity"))

(deftest reader-rest-reach-control
  (testing "C3 (guard): extra args still reach the rest arm packed as a seq"
    ;; Green today on the committed builder AND required green on the scratch
    ;; gen-1: a regression guard, not a red. The first-round C2 design turns
    ;; exactly these red ((f 1 2 3) -> raw r = 3; (f 1 2 3 4) -> F18).
    (is (= [1 2 1 1 2 1] [(f 1 2 3) (f 1 2 3 4) (g 1 2 3) (h 1) (h 1 2) (h 1 2 3)]))
    "variadic reach regressed"))
