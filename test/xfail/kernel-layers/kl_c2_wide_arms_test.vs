;; gaps: JIT-01 · constraints: C2 C6
(ns kl-c2-wide-arms-test
  "JIT-01 - C2/C6 (audit B2, round 2): a fixed arm of eight or more parameters dispatches at exactly its own count - alone, or beside a rest arm whose required count is at least the arm's (the sets Clojure accepts; round 5, audit M2) - through the name or through the fn's value, one wide arm or two on one name; the rest arm takes every other count at or above its minimum."
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 C8 CONTRACT CORRECTION (2026-10-14; the decision on C8: a user namespace gets Clojure's semantics,
;; vs/docs/semantics.md). JVM Clojure 1.12.0 REFUSES at compile time every multi-arity set with a fixed arm of more
;; params than the rest arm's required count — MEASURED (clojure-1.12.0.jar, clojure.main): `(defn c2-pad-no-one ([x y]
;; :fixed) ([x & xs] :variadic))` -> CompilerException / RuntimeException "Can't have fixed arity function with more
;; params than variadic function". The rows below that asserted a runtime dispatch for such a set asserted
;; ClojureScript's count dispatch, the wrong contract here. They are now compile-refusal rows of
;; vs/test-xfail/jit-backend/probe-arity-refusal.sh (each row names the deftest it replaces): w8 / wide8-closure-free-beside-rest, wv / wide-arm-through-a-value, two-r / the two-r rows of two-wide-arms-one-name.
;; No assertion over a set Clojure accepts was removed or changed.

;; L01 kernel-layers, round-2 audit B2 / M3. Rule R1 (a call at a fixed arm's
;; count runs that arm) for the WIDE arms: eight or more fixed parameters. The
;; compiler re-frames such an arm as six parameters plus a rest (wide_def, the
;; frames take seven params at most), so the arm needs its own private name and
;; its own call rewrite; the first round's port did that only for a wide arm
;; BESIDE a rest arm, and only for the nine-parameter shape the plan's C2 test
;; names (kl_c2_reader_probes_test.vs wide-fixed-beside-rest).
;; What this file adds, each a shape the audit measured or traced:
;;  - an arm of EXACTLY eight parameters whose body mints no closure (wide_def
;;    leaves such an arm framed at eight, so a call packed to seven reaches no
;;    def) beside a rest arm;
;;  - a wide arm with NO rest arm (answers on the committed builder; the
;;    round-1 port made a call at the wide count an ArityException: a guard);
;;  - a wide arm reached through the fn's VALUE (let-bound, apply, mapv), with
;;    and without a rest arm;
;;  - TWO wide arms on one name (one registry slot per name held only one count).
;; Every call that may throw is wrapped so a wrong answer reports as a failed
;; assertion on its own deftest instead of an uncaught throw that walls the file.
;; Sources: Clojure RestFn / AFn arity dispatch (the fixed arm at its count wins,
;; the rest arm takes the others), VSv1 jit.js:1345-1372 `case <paramCount>`.
;; Leg: linked-program on the scratch gen-1 (master plan section 5); on the
;; committed builder (old kernel) the wide-beside-rest and value shapes read
;; red and the no-rest static shapes read green - see the README.

(defn- thr [g] (try (g) (catch :default e [:threw (ex-message e)])))

;; nine parameters, NO rest arm (the round-1 regression)
(defn wn ([a] :one) ([a b c d e f g h i] :nine))
;; exactly eight parameters, closure-free, NO rest arm
(defn wn8 ([a] :one) ([a b c d e f g h] :eight))
;; two wide arms on one name, no rest arm
(defn two ([a] :one) ([a b c d e f g h i] :nine) ([a b c d e f g h i j] :ten))

(deftest wide9-no-rest-arm
  (testing "a nine-param arm with NO rest arm answers at 9, the one-param arm at 1"
    ;; Green on the committed builder (a guard); the round-1 port made the 9-arg
    ;; call an ArityException (va_call returned before it consulted the wide arm).
    (is (= [:one :nine] [(thr (fn [] (wn 1))) (thr (fn [] (wn 1 2 3 4 5 6 7 8 9)))])
        "the wide arm of a defn with no rest arm lost its count")
    (is (= [:one :eight] [(thr (fn [] (wn8 1))) (thr (fn [] (wn8 1 2 3 4 5 6 7 8)))])
        "the exactly-eight arm of a defn with no rest arm lost its count")))

(deftest wide-arm-no-rest-through-a-value
  (testing "a wide arm of a defn with no rest arm, through the fn's value"
    ;; Committed builder: (g 1) threw (the value was a variadic over the wide arm).
    (is (= [:one :nine] (let [g wn] [(thr (fn [] (g 1))) (thr (fn [] (g 1 2 3 4 5 6 7 8 9)))]))
        "the wide arm's count was lost through a value, no rest arm")
    (is (= [:one :nine] [(thr (fn [] (apply wn [1]))) (thr (fn [] (apply wn [1 2 3 4 5 6 7 8 9])))])
        "the wide arm's count was lost through apply, no rest arm")))

(deftest two-wide-arms-one-name
  (testing "two wide fixed arms on one name each answer at their own count (no rest arm; the beside-a-rest-arm set is refused, L12 C8)"
    ;; One registry slot per name held one count: the last arm registered won.
    (is (= [:one :nine :ten] [(thr (fn [] (two 1))) (thr (fn [] (two 1 2 3 4 5 6 7 8 9))) (thr (fn [] (two 1 2 3 4 5 6 7 8 9 10)))])
        "one of two wide arms lost its count (static)")))

;; ── L12 round 5 (audit M2): the LEGAL wide arms beside a rest arm ────────────────────────────────────────────────────
;; The C8 retarget (above) removed the rows whose set Clojure refuses; the audit found nothing left that runs a wide
;; (8+ param) fixed arm beside a rest arm in a set Clojure ACCEPTS -- the shape L01's fw: / wide-leaf / va_call code still
;; serves. A set is legal when the rest arm's REQUIRED count is at least every fixed arm's count, so the rest arm below
;; takes the wide arm's own count as its required count. Every expected value was measured on JVM Clojure 1.12.0
;; (clojure-1.12.0.jar + spec.alpha 0.5.238 + core.specs.alpha 0.4.74, `java -cp ... clojure.main`, 2026-10-14):
;;   wl8 at 8 -> :eight, 9 args -> [:rest 1], 10 -> [:rest 2], 7 -> ArityException
;;   wl9 at 9 -> :nine, 10 -> [:rest 1], 11 -> [:rest 2], 8 -> ArityException
;;   wl2 at 9 -> :nine, 10 -> :ten, 11 -> [:rest 1], 8 -> ArityException
;;   wlm at 1 -> :one, 9 -> :nine, 10 -> [:rest 1], 2 -> ArityException
;;   through a value and apply: the same answers. Each deftest is red-first on the committed builder or green as a guard --
;;   the file's header says which legs; a wrong count reports as a failed assertion (thr), never an uncaught throw.
(defn wl8 ([a b c d e f g h] :eight) ([a b c d e f g h & r] [:rest (count r)]))      ;; exactly eight, closure-free
(defn wl9 ([a b c d e f g h i] :nine) ([a b c d e f g h i & r] [:rest (count r)]))   ;; nine
(defn wl2 ([a b c d e f g h i] :nine) ([a b c d e f g h i j] :ten) ([a b c d e f g h i j & r] [:rest (count r)]))   ;; two wide arms
(defn wlm ([a] :one) ([a b c d e f g h i] :nine) ([a b c d e f g h i & r] [:rest (count r)]))   ;; a narrow arm too

(deftest legal-wide8-beside-rest
  (is (= [:eight [:rest 1] [:rest 2]]
         [(thr (fn [] (wl8 1 2 3 4 5 6 7 8))) (thr (fn [] (wl8 1 2 3 4 5 6 7 8 9))) (thr (fn [] (wl8 1 2 3 4 5 6 7 8 9 10)))])
      "an exactly-eight fixed arm beside a rest arm of required count 8 lost its count or the rest arm's reach")
  (is (= :threw (first (thr (fn [] (wl8 1 2 3 4 5 6 7))))) "seven args reach no arm: an ArityException"))

(deftest legal-wide9-beside-rest
  (is (= [:nine [:rest 1] [:rest 2]]
         [(thr (fn [] (wl9 1 2 3 4 5 6 7 8 9))) (thr (fn [] (wl9 1 2 3 4 5 6 7 8 9 10))) (thr (fn [] (wl9 1 2 3 4 5 6 7 8 9 10 11)))])
      "a nine-param fixed arm beside a rest arm of required count 9 lost its count or the rest arm's reach")
  (is (= :threw (first (thr (fn [] (wl9 1 2 3 4 5 6 7 8))))) "eight args reach no arm: an ArityException"))

(deftest legal-wide-arm-through-a-value
  (is (= [:nine [:rest 1]] (let [g wl9] [(thr (fn [] (g 1 2 3 4 5 6 7 8 9))) (thr (fn [] (g 1 2 3 4 5 6 7 8 9 10)))]))
      "the wide arm's count was lost through a let-bound value")
  (is (= [:nine [:rest 2]] [(thr (fn [] (apply wl9 [1 2 3 4 5 6 7 8 9]))) (thr (fn [] (apply wl9 [1 2 3 4 5 6 7 8 9 10 11])))])
      "the wide arm's count was lost through apply")
  (is (= [:eight [:rest 1]] (mapv (fn [n] (thr (fn [] (apply wl8 (range n))))) [8 9]))
      "the exactly-eight arm's count was lost through apply over a range"))

(deftest legal-two-wide-arms-beside-rest
  (is (= [:nine :ten [:rest 1]]
         [(thr (fn [] (wl2 1 2 3 4 5 6 7 8 9))) (thr (fn [] (wl2 1 2 3 4 5 6 7 8 9 10))) (thr (fn [] (wl2 1 2 3 4 5 6 7 8 9 10 11)))])
      "one of two wide arms beside a rest arm lost its count")
  (is (= :threw (first (thr (fn [] (wl2 1 2 3 4 5 6 7 8))))) "eight args reach no arm: an ArityException"))

(deftest legal-narrow-and-wide-arms-beside-rest
  (is (= [:one :nine [:rest 1]] [(thr (fn [] (wlm 1))) (thr (fn [] (wlm 1 2 3 4 5 6 7 8 9))) (thr (fn [] (wlm 1 2 3 4 5 6 7 8 9 10)))])
      "the one-param arm, the wide arm or the rest arm lost its count")
  (is (= :threw (first (thr (fn [] (wlm 1 2))))) "two args reach no arm: an ArityException"))
