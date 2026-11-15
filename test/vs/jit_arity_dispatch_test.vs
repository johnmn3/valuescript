(ns kl-c2-arity-dispatch-test
  "JIT-01 - C1/C4 over the arity sets Clojure accepts: a call at a fixed arm's parameter count runs that fixed arm whichever order the arms are written in (R1); the rest arm takes every count at or above its required count (R2); a count below every arm is an ArityException. The sets Clojure refuses (a fixed arm above the rest arm's required count) are compile-refusal rows, not dispatch rows: test-xfail/jit-backend/compile_refusals_test.vs and probe-arity-refusal.sh."
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 C8 CONTRACT CORRECTION (2026-10-14; the decision on C8: a user namespace gets Clojure's semantics,
;; vs/docs/semantics.md). JVM Clojure 1.12.0 REFUSES at compile time every multi-arity set with a fixed arm of more
;; params than the rest arm's required count — MEASURED (clojure-1.12.0.jar, clojure.main): `(defn c2-pad-no-one ([x y]
;; :fixed) ([x & xs] :variadic))` -> CompilerException / RuntimeException "Can't have fixed arity function with more
;; params than variadic function". The rows below that asserted a runtime dispatch for such a set asserted
;; ClojureScript's count dispatch, the wrong contract here. They are now compile-refusal rows of
;; vs/test-xfail/jit-backend/probe-arity-refusal.sh (each row names the deftest it replaces): c2-variadic-first / variadic-first-fixed-wins, c2-fixed-first / fixed-first-control, c2-three-arity / three-arity-variadic-middle, c2-pad-one / pad-one-short-hits-fixed-one-arity, c2-pad-two / pad-one-short-hits-fixed-one-arity-variadic-last, c2-pad-no-one / pad-one-short-no-fixed-arm (D2d).
;; No assertion over a set Clojure accepts was removed or changed.

;; Relocated from vs/test/vs/jit_arity_dispatch_test.vs (L01 kernel-layers).
;; Constraints: C1 (R1 - the fixed arm wins at its count even when the rest
;; arm's parameter count is the same number; Clojure RestFn.invoke(N) overrides
;; win over doInvoke; VSv1 src/vs/jit.js:1345-1372@1b37d45e `case <paramCount>`
;; answers the fixed `case 2` first), C4 (R2 at N = F - the rest arm runs with
;; its rest parameter bound to the N - F trailing arguments as a seq, nil when
;; N = F; Clojure RestFn.doInvoke, ArraySeq.create of the remainder, nil when
;; empty).
;; Mechanics (read at HEAD): program_runtime.vs masplit splits the def into one
;; IRDef per arity under ONE name; sv_walk's IRDef arm calls va_mark, which
;; registers va:<name> -> the rest arm's full parameter count and clears the
;; rest flag (+40); va_call then packs EVERY call of that name with N >=
;; count-1 to count arguments, so (f 1 2) arrives as (f 1 2 (seq-rest nil)) and
;; THE LINK (boot.vs lk_dres, "the first program def at arity n") resolves it
;; to the rest arm.
;; LEG-PINNING: vs test IS the wasm leg; a gapped form walls the file (rc 77),
;; no silent JS fallback exists. Each defn below was verified to compile
;; (vs run rc 0) and misdispatch as stated.

;; -- D2: the argc = pc-1 nil-padding bug (NEW, bigger than documented C2) -----
;; Found implementing C2 (2026-10-11). A call with argc EXACTLY ONE SHORT of a
;; ([x & xs]) variadic arm's pc is padded with nils to pc BEFORE dispatch --
;; even when a fixed arm with pc == argc exists, or when NO arm takes argc
;; (Clojure: ArityException). The padding fires only at argc = pc-1: argc=0
;; still throws ArityException, and a ([x y z & zs]) arm (pc=4) does not pad
;; argc=1 or argc=2. So this is not the documented same-count misdispatch; it
;; is a call-site packing bug that also INVOKES fixed arms with a missing
;; (nil) argument.

(defn c2-pad-first ([x & xs] :variadic) ([a] :one))
(deftest pad-one-short-variadic-first
  (testing "D2c: argc=1 reaches the fixed 1-arity when the variadic arm is first"
    ;; Buggy today: :variadic.
    (is (= :one (c2-pad-first 1)))
    "argc=1 was padded to 2 and stole by the first variadic arm"))


;; ── L12 round 5 (audit M2): the dispatch rows over the sets Clojure ACCEPTS ──────────────────────────────────────────
;; The C8 retarget removed six rows whose set Clojure refuses; what stays legal is every set whose rest arm's REQUIRED count is at least
;; every fixed arm's count. Those are the shapes the same-count misdispatch (D2) and the argc = pc-1 padding fire on, so the rows
;; below restate the dispatch contract over them: a fixed arm wins at its own count whichever order the arms are written in, the
;; rest arm takes every count at or above its required count, a count below every arm is an ArityException. JVM Clojure 1.12.0
;; (clojure-1.12.0.jar + spec.alpha 0.5.238 + core.specs.alpha 0.4.74, `java -cp ... clojure.main`, 2026-10-14):
;;   lg-fixed-first  (1 2) -> :fixed   (1 2 3) -> [:rest (3)]   (1) -> ArityException
;;   lg-rest-first   the same answers with the arms written the other way round
;;   lg-three        () -> :zero  (1) -> :one  (1 2) -> [:rest (2)]
;; Every call that may throw is wrapped so a wrong answer is a failed assertion of its own deftest.
(defn- lg-thr [g] (try (g) (catch :default e :threw)))

(defn lg-fixed-first ([a b] :fixed) ([x y & xs] [:rest xs]))
(defn lg-rest-first ([x y & xs] [:rest xs]) ([a b] :fixed))
(defn lg-three ([] :zero) ([a] :one) ([x & xs] [:rest xs]))

(deftest legal-fixed-arm-wins-at-its-count-fixed-first
  (is (= [:fixed [:rest '(3)] :threw]
         [(lg-thr (fn [] (lg-fixed-first 1 2))) (lg-thr (fn [] (lg-fixed-first 1 2 3))) (lg-thr (fn [] (lg-fixed-first 1)))])
      "the fixed arm at its own count, the rest arm above it, an ArityException below both"))

(deftest legal-fixed-arm-wins-at-its-count-rest-first
  (is (= [:fixed [:rest '(3)] :threw]
         [(lg-thr (fn [] (lg-rest-first 1 2))) (lg-thr (fn [] (lg-rest-first 1 2 3))) (lg-thr (fn [] (lg-rest-first 1)))])
      "the answers do not depend on the order the arms are written in"))

(deftest legal-three-arities-with-a-rest-arm
  (is (= [:zero :one [:rest '(2)]]
         [(lg-thr (fn [] (lg-three))) (lg-thr (fn [] (lg-three 1))) (lg-thr (fn [] (lg-three 1 2)))])
      "0 / 1 / 2 args reach the zero-arity arm, the one-arity arm and the rest arm"))

(deftest legal-sets-through-a-value
  (is (= [:fixed [:rest '(3)]] (let [g lg-fixed-first] [(lg-thr (fn [] (g 1 2))) (lg-thr (fn [] (g 1 2 3)))]))
      "a let-bound value dispatches as the name does")
  (is (= [:fixed [:rest '(3)]] [(lg-thr (fn [] (apply lg-rest-first [1 2]))) (lg-thr (fn [] (apply lg-rest-first [1 2 3])))])
      "apply dispatches as the name does"))
