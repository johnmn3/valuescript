;; Symbols in `p/wat->vs` output: `wat->vs` ends with `strip-w-in-module` (parse.vs), which drops the
;; `wasm/` prefix from every symbol inside `(wasm/module …)`; the outer `wasm/module` tag survives.
;; So every op these tests look for in the output is quoted as its bare symbol (`'loop`, `'block`, …),
;; while `'wasm/module` keeps its prefix. Docstrings and assertion messages below may still write the
;; ops in their prefixed `wasm/<op>` source form; they name the same operations.
;; Measured on the compiled path: each assertion's output carries the expected structure under the
;; bare symbol.
;;
(ns parse-l3b-recur-test
  "Level-3b — set!-to-recur coverage expansion.

   Two extensions over the existing collapse-let-block-loop:
     G1. split-recur-tail accepts set!s in any order (reordered to
         match binding-names). Previously required exact ordering,
         which clang's register-allocator output doesn't honor.
     G2. collapse-let-bare-loop: bare (wasm/loop $L body… set!s
         (wasm/br-if $L cond)) with no outer (wasm/block) wrapper →
         (wasm/loop [bindings] body… (wasm/when cond (wasm/recur new-vals))).

   Impl note: helpers use pure loop/recur — no atoms."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.parse :as p]))

(defn- walk-collect [pred form]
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

(defn- has-form? [head-sym form]
  (seq (walk-collect
         (fn [f] (and (seq? f) (= head-sym (first f))))
         form)))

(defn- find-loop [form]
  (first (walk-collect
           (fn [f]
             (and (seq? f)
                  (= 'loop (first f))
                  (vector? (nth f 1 nil))))
           form)))

;; ---------------------------------------------------------------------------
;; G1 — canonical block+loop, set!s in REVERSED order vs bindings
;; ---------------------------------------------------------------------------

(def ^:private canonical-reverse-order
  ;; let bindings: [i, acc]; set!s in body: (set! acc …) then (set! i …)
  ;; Previously rejected (exact-order check); now accepted.
  "(module (func $f (param $n i32) (result i32) (local $i i32) (local $acc i32) (local.set $i (i32.const 0)) (local.set $acc (i32.const 0)) (block $BRK (loop $L (br_if $BRK (i32.ge_s (local.get $i) (local.get $n))) (local.set $acc (i32.add (local.get $acc) (local.get $i))) (local.set $i (i32.add (local.get $i) (i32.const 1))) (br $L))) (local.get $acc)))")

(deftest g1-block-loop-reverse-order-set
  (testing "set!s in reverse binding order now collapse to (wasm/loop [bindings] …)"
    (let [vs-form (p/wat->vs canonical-reverse-order)
          loop-with-bindings (find-loop vs-form)]
      (is (some? loop-with-bindings)
          (str "expected (wasm/loop [bindings] …); got form: " vs-form))
      ;; Loop body should contain (wasm/recur …), NOT surviving (wasm/set! …).
      (is (has-form? 'recur vs-form)
          (str "expected (wasm/recur …) in collapsed form; got: " vs-form)))))

;; ---------------------------------------------------------------------------
;; G2 — bare loop (no outer block) with (br-if $L cond) tail
;; ---------------------------------------------------------------------------

(def ^:private bare-loop
  ;; (loop $L (set! $i (+ $i 1)) (br_if $L (< $i $x)))
  ;; No surrounding block. $i is let-bound at 0, updated each iteration,
  ;; loop exits when $i >= $x.
  "(module (func $f (param $x i32) (result i32) (local $i i32) (local.set $i (i32.const 0)) (loop $L (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $L (i32.lt_s (local.get $i) (local.get $x)))) (local.get $i)))")

(deftest g2-bare-loop-collapses
  (testing "bare (wasm/loop $L … set! … br-if $L cond) → (wasm/loop [bindings] … (wasm/when cond (wasm/recur …)))"
    (let [vs-form (p/wat->vs bare-loop)
          loop-with-bindings (find-loop vs-form)]
      (is (some? loop-with-bindings)
          (str "expected (wasm/loop [bindings] …); got form: " vs-form))
      (is (has-form? 'recur vs-form)
          (str "expected (wasm/recur …); got form: " vs-form))
      (is (has-form? 'when vs-form)
          (str "expected (wasm/when cond (wasm/recur …)); got form: " vs-form)))))

;; ---------------------------------------------------------------------------
;; G3 — bare loop where label is referenced MID-body: safety gate blocks collapse
;; ---------------------------------------------------------------------------

(def ^:private bare-loop-midref
  ;; Contains (br_if $L cond) in the middle of the body, not just at tail.
  ;; Collapse must abort — otherwise the mid-body branch loses its target.
  "(module (func $f (param $x i32) (result i32) (local $i i32) (local.set $i (i32.const 0)) (loop $L (br_if $L (i32.lt_s (local.get $i) (i32.const 3))) (local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $L (i32.lt_s (local.get $i) (local.get $x)))) (local.get $i)))")

(deftest g3-midbody-ref-blocks-collapse
  (testing "mid-body (br-if $L) prevents unsafe collapse"
    ;; tag-translate is the last uplift pass and rewrites every surviving (wasm/block $L …) /
    ;; (wasm/loop $L …), so no labeled loop survives in the output; what this test checks is the
    ;; safety gate: the split-recur-tail collapse must REFUSE — no loop with a binding vector binds
    ;; `i` — and the counter keeps its let + set! (it must not be frozen at its initial 0).
    ;;
    ;; Measured on the compiled path:
    ;;   (wasm/module (defn- f [x] (let [i 0] (loop [] (when (< i 3) (recur)) (do (set! i (+ i 1)) …)) i)))
    (let [vs-form (p/wat->vs bare-loop-midref)
          bound-loop (first (walk-collect
                              (fn [f] (and (seq? f) (= 'loop (first f))
                                           (vector? (nth f 1 nil))
                                           (pos? (count (nth f 1)))))
                              vs-form))]
      (is (nil? bound-loop)
          (str "expected no (loop [bindings…] …) collapse; got: " vs-form))
      (is (has-form? 'set! vs-form)
          (str "expected the counter to stay a let + set!; got: " vs-form)))))
