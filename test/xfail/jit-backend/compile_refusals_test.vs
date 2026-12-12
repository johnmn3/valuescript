;; gaps: L12-R5-M3 · constraints: L12 round 5 audit M3
(ns vs.jit-backend-compile-refusals-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [clojure.string :as str]))

;; L12 round 5 (audit M3): the compile-time refusals of work L12 as `deftest`s a `vs test` run reaches.
;;
;; Before: the fifteen arity-refusal rows (C8), `Can't call nil` (C3) and the validity gate (C7) lived as shell probes
;; (probe-arity-refusal.sh, probe-call-head-nil.sh, probe-validate-jit-tests.sh) that only pin anything when someone runs them
;; with a builder carrying the analyzer. A refusal is a compile-time event, so it cannot be an `eval` row -- but a program
;; can drive the pipeline the compile verb drives, as source_loc_test.vs does: read (vs.reader/read-string-all), analyze
;; (vs.analyzer/vs-analyze) in a user namespace context. The analyzer throws the refusal (`vs-compile-error!`); a deftest
;; catches it and compares the message. Same rows, same JVM Clojure 1.12.0 wording (measured 2026-10-14, clojure-1.12.0.jar +
;; spec.alpha 0.5.238 + core.specs.alpha 0.4.74):
;;   (fn ([a b] 1) ([x & b] 2))   -> Can't have fixed arity function with more params than variadic function
;;   (fn ([x] 1) ([y] 2))         -> Can't have 2 overloads with same arity
;;   (fn ([& a] 1) ([x & b] 2))   -> Can't have more than 1 variadic overload
;;   (nil 1)                      -> Can't call nil
;; and the legal sets Clojure answers analyze without a throw. The validity half of C7 is permanent as closure_width_test.vs
;; itself: `vs test` refuses an invalid module (WALLED invalid module) when it runs the file's linked module.
;;
;; Leg: a builder that carries analyzer.vs `fn-arities-error` / the nil-head arm (a member link over a generation, or the next
;; landing); on the committed builder the refusals are absent and each row reads FAIL. It lives in test/xfail/ until a landing
;; carries those arms, then moves to vs/test/vs/ (a default-suite file must pass on the committed builder).

(defn- refusal [src]
  (let [forms (an/form-vec (rd/read-string-all src nil))
        ns    (sc/nsc-new nil)]
    (try
      (loop [i 0]
        (when (< i (count forms))
          (an/vs-analyze (jw/ir-nth forms i) (sc/sc-new) ns nil)
          (recur (+ i 1))))
      nil
      (catch :default e (str (ex-message e))))))

(def ^:private fixed-above
  "Can't have fixed arity function with more params than variadic function")

(defn- refuses? [src msg]
  (let [r (refusal src)] (and (string? r) (str/includes? r msg))))

(deftest arity-sets-clojure-refuses-fixed-above-the-rest-arm
  (testing "each row of probe-arity-refusal.sh whose set is a fixed arm above the rest arm's required count"
    (doseq [src ["(defn nf1-f2 ([x & xs] xs) ([x y] :fixed))"
                 "(defn c2-variadic-first ([x & xs] :variadic) ([x y] :fixed))"
                 "(defn c2-fixed-first ([x y] :fixed) ([x & xs] :variadic))"
                 "(defn c2-three-arity ([a] :one) ([x & xs] :variadic) ([x y] :fixed))"
                 "(defn c2-pad-one ([a] :one) ([x & xs] :variadic) ([x y] :fixed))"
                 "(defn c2-pad-two ([a] :one) ([x y] :fixed) ([x & xs] :variadic))"
                 "(defn c2-pad-no-one ([x y] :fixed) ([x & xs] :variadic))"
                 "(defn k ([a & r] :rest) ([a b c] :three))"
                 "(defn w9 ([a b c d e f g h i] :nine) ([a & r] [:rest (count r)]))"
                 "(defn w8 ([a b c d e f g h] :eight) ([a & r] [:rest (count r)]))"
                 "(defn wv ([a b c d e f g h i] :nine) ([a & r] [:rest (count r)]))"
                 "(defn two-r ([a b c d e f g h i] :nine) ([a b c d e f g h i j] :ten) ([a & r] [:rest (count r)]))"
                 "(fn nm ([a b] 1) ([x & b] 2))"]]
      (is (refuses? src fixed-above) src))))

(deftest arity-sets-clojure-refuses-duplicates
  (is (refuses? "(fn ([x] 1) ([y] 2))" "Can't have 2 overloads with same arity"))
  (is (refuses? "(fn ([& a] 1) ([x & b] 2))" "Can't have more than 1 variadic overload")))

(deftest arity-sets-clojure-accepts-analyze
  (testing "the legal sets of probe-arity-refusal.sh's guard rows, and the wide-arm-beside-rest sets of kl_c2_wide_arms_test.vs"
    (doseq [src ["(defn ok1 ([x & xs] :v) ([a] :one))"
                 "(defn ok2 ([a b] :f) ([x y & xs] :v))"
                 "(defn ok3 ([] :z) ([& r] r))"
                 "(defn wl8 ([a b c d e f g h] :eight) ([a b c d e f g h & r] [:rest (count r)]))"
                 "(defn wl9 ([a b c d e f g h i] :nine) ([a b c d e f g h i & r] [:rest (count r)]))"]]
      (is (nil? (refusal src)) src))))

(deftest a-language-namespace-is-not-checked
  (testing "the language-namespace marker: the refusal is for user namespaces (semantics.md); the compiler's own sources are not scanned for it"
    ;; the compile verb threads a fresh context per (ns ..) form; a program drives the pipeline with the context it built, whose attr-map
    ;; is the marker's reader map form (analyzer-scope nsc-lang? reads it). Its text is built at run time (UN §4: no source file
    ;; spells it). UN §3 N.6 deletes nsc-lang? and has fn-arities-error check every namespace, so this row's answer changes there.
    (let [meta-form (jw/ir-nth (an/form-vec (rd/read-string-all (str "{:vs" "/lang true}") nil)) 0)
          forms     (an/form-vec (rd/read-string-all "(defn q ([x y] :f) ([x & xs] :v))" nil))
          ns        (sc/nsc-new nil)]
      (sc/nsc-set-meta! ns meta-form)
      (is (true? (sc/nsc-lang? ns)))
      (is (nil? (try (an/vs-analyze (jw/ir-nth forms 0) (sc/sc-new) ns nil) nil
                     (catch :default e (str (ex-message e)))))))))

(deftest the-cljs-dialect-keeps-clojurescripts-contract
  (testing "(--vs-dialect \"cljs\"): ClojureScript only warns (:variadic-max-arity); its count dispatch serves the set (L12 round 5, M5)"
    ;; the directive flips the analyzer's process-global `cljs-dialect` atom, so it is put back before any assertion that follows
    (let [r (refusal "(--vs-dialect \"cljs\") (defn c2 ([x y] :fixed) ([x & xs] :variadic))")]
      (refusal "(--vs-dialect \"clj\")")
      (is (nil? r)))))

(deftest a-nil-head-is-refused
  (is (refuses? "(nil 1)" "Can't call nil"))
  (testing "a computed head that is nil at run time is not a compile-time refusal"
    (is (nil? (refusal "(defn f [g] (g 1))")))))
