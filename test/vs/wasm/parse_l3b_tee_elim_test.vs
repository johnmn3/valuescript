;; Symbols in `p/wat->vs` output: `wat->vs` ends with `strip-w-in-module` (parse.vs), which drops the
;; `wasm/` prefix from every symbol inside `(wasm/module …)`; the outer `wasm/module` tag survives.
;; So every op these tests look for in the output is quoted as its bare symbol (`'loop`, `'block`, …),
;; while `'wasm/module` keeps its prefix. Docstrings and assertion messages below may still write the
;; ops in their prefixed `wasm/<op>` source form; they name the same operations.
;; Measured on the compiled path: each assertion's output carries the expected structure under the
;; bare symbol.
;;
(ns parse-l3b-tee-elim-test
  "Level-3b test — single-use (wasm/local-tee x v) elimination.

   Precondition for elim: `x` has zero READ occurrences anywhere in
   the enclosing defn body. Writes to `x` via (wasm/set! x …) or other
   (wasm/local-tee x …) elsewhere don't count — if nothing reads x, the
   tee's set-component is dead and reduces to just v.

   Impl note: walk uses loop/recur with an explicit work-stack.
   atom/swap!/letfn returning from a defn wraps the return value in
   a Promise in the current VS runtime — avoid."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.parse :as p]))

(defn- walk-collect
  "Depth-first walk; return vector of sub-forms where `pred` truthy."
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

(defn- tee-form? [f]
  (and (seq? f) (= 'local-tee (first f))))

(defn- count-tees [form]
  (count (walk-collect tee-form? form)))

;; ---------------------------------------------------------------------------
;; Synthetic WAT — three scenarios.
;; ---------------------------------------------------------------------------

;; G1: dead tee. local.tee $l1 inside a return; $l1 never read again.
;; Shape parses to: (wasm/return (wasm/local-tee l1 (wasm/+ x 1)))
;; After elim:      (wasm/return (wasm/+ x 1))
(def ^:private dead-tee-wat
  "(module (func $f (param $x i32) (result i32) (local $l1 i32) (return (local.tee $l1 (i32.add (local.get $x) (i32.const 1))))))")

;; G2: live tee — tee-elim must NOT fire (l1 has ≥1 read elsewhere).
;; The prefixing (local.set $l1 …) stays a statement (a valued fn's
;; leading sets are no let inits).
;;   Shape parses to:
;;     (wasm/let [l1 0] (wasm/set! l1 5) (wasm/+ (wasm/local-tee l1 10) l1))
(def ^:private live-tee-wat
  "(module (func $f (param $x i32) (result i32) (local $l1 i32) (local.set $l1 (i32.const 5)) (i32.add (local.tee $l1 (i32.const 10)) (local.get $l1))))")

;; G3: two tees, one live (l1, read after), one dead (l2, never read).
;; Both locals prefixed with (local.set …), statements.
;;   Shape parses to:
;;     (wasm/let [l1 0 l2 0]
;;       (wasm/set! l1 5) (wasm/set! l2 7)
;;       (wasm/+ (wasm/local-tee l1 10) (wasm/+ l1 (wasm/local-tee l2 99))))
;;   After tee-elim:
;;     (wasm/let [l1 0 l2 0]
;;       (wasm/set! l1 5) (wasm/set! l2 7)
;;       (wasm/+ (wasm/local-tee l1 10) (wasm/+ l1 99)))
(def ^:private mixed-tees-wat
  "(module (func $f (param $x i32) (result i32) (local $l1 i32) (local $l2 i32) (local.set $l1 (i32.const 5)) (local.set $l2 (i32.const 7)) (i32.add (local.tee $l1 (i32.const 10)) (i32.add (local.get $l1) (local.tee $l2 (i32.const 99))))))")

;; ===========================================================================
;; G1 — dead tee is eliminated
;; ===========================================================================

(deftest g1-dead-tee-eliminated
  (testing "(wasm/local-tee x v) with 0 reads of x → rewritten to v"
    (let [vs-form (p/wat->vs dead-tee-wat)
          tees (count-tees vs-form)]
      (is (zero? tees)
          (str "expected 0 surviving (wasm/local-tee …); got " tees
               " in form: " vs-form)))))

;; ===========================================================================
;; G2 — live tee is preserved
;; ===========================================================================

(deftest g2-live-tee-preserved
  (testing "(wasm/local-tee x v) followed by a read of x → preserved"
    (let [vs-form (p/wat->vs live-tee-wat)
          tees (count-tees vs-form)]
      (is (pos? tees)
          (str "expected ≥1 surviving (wasm/local-tee …); got " tees
               " in form: " vs-form)))))

;; ===========================================================================
;; G3 — mixed: one tee eliminated, one preserved
;; ===========================================================================

(deftest g3-mixed-tees
  (testing "live tee survives, dead tee eliminated"
    (let [vs-form (p/wat->vs mixed-tees-wat)
          tees (walk-collect tee-form? vs-form)]
      (is (= 1 (count tees))
          (str "expected exactly 1 surviving tee (the live l1); got "
               (count tees) ": " tees))
      ;; The survivor should be the l1 tee (live), not the l2 tee (dead).
      (when (= 1 (count tees))
        (let [survivor (first tees)
              target (nth survivor 1)]
          (is (= 'i target)  ; L3c renames l1 → i (local pool)
              (str "expected survivor's target to be l1 (live); "
                   "got " target)))))))
