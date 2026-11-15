;; Symbols in `p/wat->vs` output: `wat->vs` ends with `strip-w-in-module` (parse.vs), which drops the
;; `wasm/` prefix from every symbol inside `(wasm/module …)`; the outer `wasm/module` tag survives.
;; So every op these tests look for in the output is quoted as its bare symbol (`'loop`, `'block`, …),
;; while `'wasm/module` keeps its prefix. Docstrings and assertion messages below may still write the
;; ops in their prefixed `wasm/<op>` source form; they name the same operations.
;; Measured on the compiled path: each assertion's output carries the expected structure under the
;; bare symbol.
;;
(ns parse-l3b-tee-hoist-test
  "Level-3b test — a first-use tee is not hoisted into its let's init.

   The tee-to-let hoist rewrote (wasm/let [x 0 …] body…), where the
   first occurrence of x in body is a (wasm/local-tee x v), to the let
   binding x to v and the tee read as a bare x. It is retired: the
   re-emitted program was another — the init a local.set at the let's
   head (inside `(block (result T) …)` in a valued fn), the tee a
   local.get — and VS-authored WAT passes through wat->vs unchanged
   (MEASURED: the parity driver's L3b twins, toolchain/dsl-backend-parity,
   hoisted the backend's first-use tees). G1 pins the tee staying; G2
   and G3 the two shapes the hoist itself declined.

   Impl note: walkers pure loop/recur or recursive defn with direct
   returns — no atoms, no Promise-wrap."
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

(defn- tee-form? [f]
  (and (seq? f) (= 'local-tee (first f))))

(defn- let-form? [f]
  (and (seq? f) (= 'let (first f))))

(defn- find-first [pred form]
  (first (walk-collect pred form)))

(defn- let-binding-init
  "In (wasm/let [n1 i1 n2 i2 …] …) find the init paired with `name`.
   Handles both sugared and :- annotated shapes."
  [let-form name]
  (let [bs (nth let-form 1)]
    (loop [i 0]
      (cond
        (>= i (count bs)) nil
        (= :- (nth bs (inc i) nil))
        (if (= name (nth bs i))
          (nth bs (+ i 3))
          (recur (+ i 4)))
        :else
        (if (= name (nth bs i))
          (nth bs (inc i))
          (recur (+ i 2)))))))

;; ---------------------------------------------------------------------------
;; Synthetic WAT fixtures.
;; ---------------------------------------------------------------------------

;; G1: a first-use tee — the hoist's shape. First use of $l1 is
;; (local.tee $l1 (local.get $x)); it stays:
;;   (wasm/let [l1 0] (wasm/+ (wasm/local-tee l1 x) l1))   [single-use-tee-elim
;;                                                          does not fire: l1
;;                                                          has a read]
(def ^:private hoistable-wat
  "(module (func $f (param $x i32) (result i32) (local $l1 i32) (i32.add (local.tee $l1 (local.get $x)) (local.get $l1))))")

;; G2: self-ref inside tee. Can't hoist because v references $l1.
;;   (local.tee $l1 (i32.add (local.get $l1) 1))
(def ^:private self-ref-wat
  "(module (func $f (param $x i32) (result i32) (local $l1 i32) (i32.add (local.tee $l1 (i32.add (local.get $l1) (i32.const 1))) (local.get $l1))))")

;; G3: read before tee. Can't hoist because first use is a read.
;;   (i32.add (local.get $l1) (local.tee $l1 (local.get $x)))
(def ^:private read-first-wat
  "(module (func $f (param $x i32) (result i32) (local $l1 i32) (i32.add (local.get $l1) (local.tee $l1 (local.get $x)))))")

;; ===========================================================================
;; G1 — a first-use tee stays: hoisting it into the let changed the program
;; ===========================================================================

(deftest g1-first-use-tee-stays
  (testing "first-use tee with external v → the binding keeps its 0, the tee stays a tee"
    (let [vs-form (p/wat->vs hoistable-wat)
          lf (find-first let-form? vs-form)
          init (when lf (let-binding-init lf 'i))  ; L3c renames l1 → i
          teess (walk-collect tee-form? vs-form)]
      (is lf (str "expected a (wasm/let …) in form: " vs-form))
      (is (= 0 init)
          (str "expected l1's init to stay 0; got "
               init " in form: " vs-form))
      (is (= 1 (count teess))
          (str "expected the tee to stay; got " teess)))))

;; ===========================================================================
;; G2 — self-referencing tee is NOT hoisted
;; ===========================================================================

(deftest g2-self-ref-tee-not-hoisted
  (testing "tee whose v references the tee's target → preserved"
    (let [vs-form (p/wat->vs self-ref-wat)
          lf (find-first let-form? vs-form)
          init (when lf (let-binding-init lf 'i))  ; L3c renames l1 → i
          teess (walk-collect tee-form? vs-form)]
      (is lf (str "expected a (wasm/let …) in form: " vs-form))
      (is (= 0 init)
          (str "expected l1's init to remain 0 (self-ref blocks hoist); "
               "got " init))
      (is (pos? (count teess))
          (str "expected tee to survive; form: " vs-form)))))

;; ===========================================================================
;; G3 — tee preceded by a read is NOT hoisted
;; ===========================================================================

(deftest g3-read-first-not-hoisted
  (testing "first use of l1 is a read → hoist would change semantics → skip"
    (let [vs-form (p/wat->vs read-first-wat)
          lf (find-first let-form? vs-form)
          init (when lf (let-binding-init lf 'i))  ; L3c renames l1 → i
          teess (walk-collect tee-form? vs-form)]
      (is lf (str "expected a (wasm/let …) in form: " vs-form))
      (is (= 0 init)
          (str "expected l1's init to remain 0 (read-first blocks hoist); "
               "got " init))
      (is (pos? (count teess))
          (str "expected tee to survive; form: " vs-form)))))
