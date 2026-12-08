;; gaps: EM4-IDENTITY · constraints: EM4 (EM4-REPORT.md §9)
;; arg_identity_test.vs — EM4, 2026-10-19 ET, red-first on this base's builder (main 620e4c4f06's valuescript.wasm).
;; A value passed to a fn is that value: `identical?` to what the caller passed (Clojure: a call passes references).
;; On this builder it is not, wherever the value reaches the callee through a seq:
;;   - a fn's rest args ([& xs]) — the elements are copies (a new address each call, vs.core/rt-addr);
;;   - a list: (first (list f)) is a copy, (first [f]) is f;
;;   - so every protocol method with several signatures, which vs.macros/expand-defprotocol-leg lowers to ONE variadic
;;     defn — (defn m [this & args__] (apply (P--vs-fn "m" this) this args__)) — hands its impl a copy of each
;;     argument; a one-signature method (a fixed-arity defn) passes the value itself.
;; Found as eve's reference tag on VS (EM5's reference-tag-test: a fn as an eve map key read back nil): eve.core's
;; ILookup has two signatures, so EveHashMap's -lookup got a copy of the fn, eve's reference table (keyed by identity)
;; issued the copy a new handle, and the key's bytes no longer matched. Every value is copied, not only fns (a map, a
;; vector, inc) — for a collection argument that is a deep copy per call.
;; JVM Clojure 1.12: every assertion below passes (the same forms at a REPL, 2026-10-19 ET).
;; Leg: VS_CLJ_ROOTS= vs compile arg_identity_test.vs -o t.wasm && wasmtime run -W threads=y -W shared-memory=y \
;;   -W exceptions=y t.wasm   (deftests run as the namespace loads; the last line is `N passed, M failed`)
;; This builder: 6 passed, 6 failed (the controls pass). The fix is VS-side: the protocol lowering emits one arity per
;; signature (a multi-arity defn — `(defn g2 ([a] …) ([a b] …))` runs on this builder, contrary to the comment in
;; expand-defprotocol-leg), and the seq rows need the kernel's list / rest-arg storage to hold the value itself. Both
;; are corpus changes (macros.vs; the kernel), so they land with a builder, not from EM4 (EM4-REPORT.md §9).
(ns em4.arg-identity-test
  (:require [clojure.test :refer [deftest is testing]]))

(defprotocol IOne (-one [o k]))
(defprotocol ITwo (-two [o k] [o k nf]))
(deftype T []
  IOne (-one [_ k] k)
  ITwo (-two [_ k] k) (-two [_ k nf] k))

(defn closure [n] (fn [x] (+ x n)))
(def f (closure 41))
(def m {:a 1})
(def v [1 2])

(defn rest-first [& xs] (first xs))
(defn rest-second [a & xs] (first xs))

(deftest a-protocol-method-with-several-signatures-gets-the-value-itself
  (is (identical? f (-two (T.) f)) "a fn, two-arg signature")
  (is (identical? f (-two (T.) f :nf)) "a fn, three-arg signature")
  (is (identical? m (-two (T.) m)) "a map")
  (testing "control: a one-signature method"
    (is (identical? f (-one (T.) f)))
    (is (identical? m (-one (T.) m)))))

(deftest a-rest-arg-is-the-value-passed
  (is (identical? f (rest-first f)))
  (is (identical? v (rest-second 0 v))))

(deftest a-list-holds-the-value-itself
  (is (identical? f (first (list f))))
  (testing "control: a vector, apply over a vector, a multi-arity fn"
    (is (identical? f (first [f])))
    (is (identical? f (apply identity [f])))
    (is (identical? f ((fn ([a] a) ([a b] b)) f)))
    (is (identical? f ((fn ([a] a) ([a b] b)) 0 f)))))
