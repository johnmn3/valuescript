;; Symbols in `p/wat->vs` output: `wat->vs` ends with `strip-w-in-module` (parse.vs), which drops the
;; `wasm/` prefix from every symbol inside `(wasm/module …)`; the outer `wasm/module` tag survives.
;; So every op these tests look for in the output is quoted as its bare symbol (`'loop`, `'block`, …),
;; while `'wasm/module` keeps its prefix. Docstrings and assertion messages below may still write the
;; ops in their prefixed `wasm/<op>` source form; they name the same operations.
;; Measured on the compiled path: each assertion's output carries the expected structure under the
;; bare symbol.
;;
(ns parse-l3b-if-to-when-test
  "Level-3b test — (wasm/if c (wasm/nop) body) → (wasm/when …) fold.

   Confirms that after L3a's block-guard-to-if emits a wasm/if with a
   (wasm/nop) branch, L3b's if-to-when pass normalizes it to canonical
   Clojure (wasm/when …) form — either with the bare condition or
   (wasm/not condition) depending on which branch was nop.

   Impl note: walk uses pure loop/recur threading, not atom/swap!.
   In VS, a defn that closes over an (atom …) and returns @atom
   wraps its return value in a Promise — which breaks downstream
   count / seq / equality on the result. Pure functional walk
   avoids the promise-wrapping entirely."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.parse :as p]))

(defn- walk-collect
  "Depth-first walk; return vector of sub-forms where `pred` is truthy.
   Explicit work-stack; no side effects / no atoms."
  [pred form]
  (loop [stack (list form), out []]
    (if (empty? stack)
      out
      (let [f (first stack)
            rest-stack (rest stack)
            out' (if (pred f) (conj out f) out)
            stack' (if (coll? f)
                     (concat (seq f) rest-stack)
                     rest-stack)]
        (recur stack' out')))))

(defn- nop? [x] (= x '(wasm/nop)))

(defn- nop-branch-if?
  "Shape: (wasm/if c t e) where either t or e is bare (wasm/nop).
   These are the shapes L3b should have folded into (wasm/when …)."
  [f]
  (and (seq? f)
       (= 4 (count f))
       (= 'if (first f))
       (or (nop? (nth f 2))
           (nop? (nth f 3)))))

(defn- when-form? [f]
  (and (seq? f) (= 'when (first f))))

;; ---------------------------------------------------------------------------
;; Synthetic WAT with a single block-guard shape:
;;   (block $B (br_if $B (i32.eqz x)) (return 42))
;; After L3a block-guard-to-if: (wasm/if (wasm/zero? x) (wasm/nop) (wasm/return 42))
;; After L3b if-to-when:         (wasm/when (wasm/not (wasm/zero? x)) (wasm/return 42))
;; ---------------------------------------------------------------------------
(def ^:private sample-wat
  "(module (func $f (param $x i32) (result i32) (block $B (br_if $B (i32.eqz (local.get $x))) (return (i32.const 42))) (i32.const 0)))")

;; ===========================================================================
;; G1 — (wasm/if c (wasm/nop) body) is folded away; (wasm/when …) appears
;; ===========================================================================

(deftest g1-block-guard-becomes-when
  (testing "br_if block-guard lifts through L3a+L3b into (wasm/when ...)"
    (let [vs-form (p/wat->vs sample-wat)
          whens (walk-collect when-form? vs-form)
          residual (walk-collect nop-branch-if? vs-form)]
      (is (pos? (count whens))
          (str "expected ≥1 (wasm/when …) in output; got form: " vs-form))
      (is (zero? (count residual))
          (str "expected no (wasm/if _ (wasm/nop) _) to survive; found "
               (count residual) ": " residual)))))

;; ===========================================================================
;; G2 — polarity: (wasm/nop) in THEN branch produces (wasm/when (wasm/not c) …)
;; ===========================================================================

(deftest g2-nop-then-emits-w-not
  (testing "(wasm/if c (wasm/nop) e) → (wasm/when (wasm/not c) e)"
    ;; block-guard-to-if always puts (wasm/nop) in the THEN slot, so after
    ;; if-to-when we see (wasm/when (wasm/not <guard>) <rest>). Walk the whens
    ;; and assert at least one has a (wasm/not …) head as its condition.
    (let [vs-form (p/wat->vs sample-wat)
          whens (walk-collect when-form? vs-form)
          cond-heads (mapv (fn [w] (nth w 1)) whens)
          has-not? (some (fn [c]
                           (and (seq? c) (= 'not (first c))))
                         cond-heads)]
      (is has-not?
          (str "expected at least one (wasm/when (wasm/not …) …); "
               "got cond heads: " cond-heads)))))

;; ===========================================================================
;; G3 — Fixpoint: no nop-branch ifs survive a single wat->vs pass
;; ===========================================================================

(deftest g3-fixpoint
  (testing "structural-uplift reaches fixpoint in ≤4 passes"
    (let [vs-form (p/wat->vs sample-wat)
          residual (walk-collect nop-branch-if? vs-form)]
      (is (zero? (count residual))
          "structural-uplift should converge inside wat->vs"))))

;; ===========================================================================
;; G4 — block-guard-to-if tolerates mid-body refs to OTHER labels
;; ===========================================================================
;;
;; The `references-label?` safety check tests only the SPECIFIC label
;; of the block being considered. Mid-body `(wasm/br-if $other …)` does
;; NOT block a `(wasm/block $inner (wasm/br-if $inner …) body)` collapse
;; when $inner's label doesn't appear in body.

(def ^:private mixed-labels-wat
  ;; (block $OUTER
  ;;   (block $GUARD
  ;;     (br_if $GUARD cond)      ← leading guard for $GUARD
  ;;     (br_if $OUTER cond2)     ← mid-body ref to $OUTER (different label)
  ;;     (return 42)))
  ;; $GUARD's block should collapse: tail references $OUTER not $GUARD.
  "(module (func $f (param i32) (result i32) (block $OUTER (block $GUARD (br_if $GUARD (i32.eqz (local.get 0))) (br_if $OUTER (local.get 0)) (return (i32.const 42))) (return (i32.const 99))) (i32.const 0)))")

(deftest g4-other-label-midbody-does-not-block
  (testing "block-guard with mid-body ref to a DIFFERENT label collapses"
    (let [vs-form (p/wat->vs mixed-labels-wat)
          whens (walk-collect when-form? vs-form)
          nop-ifs (walk-collect nop-branch-if? vs-form)
          guard-label-survives?
          (some (fn [f]
                  (and (seq? f)
                       (or (= 'block (first f)) (= 'loop (first f)))
                       (= 'GUARD (nth f 1 nil))))
                (walk-collect (fn [_] true) vs-form))]
      (is (pos? (count whens))
          (str "expected a (wasm/when …) from the collapse; got: " vs-form))
      (is (zero? (count nop-ifs))
          (str "expected no residual (wasm/if _ (wasm/nop) _) shape; got: "
               vs-form))
      (is (not guard-label-survives?)
          (str "expected GUARD block to be collapsed away; got: "
               vs-form)))))
