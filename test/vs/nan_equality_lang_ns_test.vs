;; vs-test-timeout: 120
(ns clojure.l10-nan-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L10 C19 (NF-1) — in a LANGUAGE namespace (strict-0 `=`) a NaN is never `=` to itself, in every shape: a `def`, a `let`,
;; a fn parameter, `apply`, a vector element, a map value; map and set lookups by a NaN key still find it.
;; Contract: VSv1 — JavaScript's === on NaN is false and _valEq is "identity then _equals" (runtime.js:1994-1998
;; @1b37d45e), so false everywhere; Clojure — Numbers.equal is false for NaN (conformance row c3016 "##NaN not
;; self-equal", test/up1-conformance/receipts/common.tsv:3017); the JVM compiler's answer for the let / fn / apply /
;; vector / map shapes is false too (oracle caveat: bb/SCI boxes every local and answers true for those — R14; the JVM's
;; `def` shape answers true only through Util.equiv's object-identity shortcut on one boxed Double, an artifact this
;; model cannot carry: its boxes are interned, vs.core/vs-identical? compares numbers by value). The pin is
;; Numbers.equal's answer in every shape.
;; Until unit N (UN §3 N.4.6) this namespace carried the language-namespace marker and pinned strict-0 `=`; since the ruling
;; of 2026-12-11 there is one number model, and every answer below is the same Numbers.equal answer, unchanged. Fails on a
;; builder whose program runtime lacks eqv_m's NaN identity arm (program_runtime.vs, commit 147bda651): R11 — `true` for
;; every shape under `clojure.mylib`.

(def nn ##NaN)

(deftest c19-nan-def-shape-not-self-equal
  (is (false? (= nn nn))))

(deftest c19-nan-let-shape-not-self-equal
  (is (false? (let [n ##NaN] (= n n)))))

(deftest c19-nan-fn-apply-vector-map-shapes
  (is (= [false false false false]
         (let [n ##NaN]
           [(= [n] [n]) (= {:a n} {:a n}) (apply = [n n]) ((fn [a b] (= a b)) n n)]))))

(deftest c19-nan-keys-still-found
  ;; key equality is eq_raw / mfm_key_eq, not eqv_m (recheck `missed` #5): passes before and after
  (is (= [1 true] (let [n ##NaN] [(get {n 1} n) (contains? #{n} n)]))))
