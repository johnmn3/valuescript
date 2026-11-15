;; Symbols in `p/wat->vs` output: `wat->vs` ends with `strip-w-in-module` (parse.vs), which drops the
;; `wasm/` prefix from every symbol inside `(wasm/module …)`; the outer `wasm/module` tag survives.
;; So every op these tests look for in the output is quoted as its bare symbol (`'loop`, `'block`, …),
;; while `'wasm/module` keeps its prefix. Docstrings and assertion messages below may still write the
;; ops in their prefixed `wasm/<op>` source form; they name the same operations.
;; Measured on the compiled path: each assertion's output carries the expected structure under the
;; bare symbol.
;;
(ns parse-dead-type-elim-test
  "Regression test for dead-type-elim's live-type? predicate.

   Pre-phase-1, `count-symbol-refs` was atom+letfn based, which
   silently returned a Promise under the IRJsAwait-on-every-deref
   wrap in ir.js. That Promise coerced to `0[object Promise]` under
   `(+ 0 Promise)` and compared false against `> 0`, so
   `live-type?` ALWAYS returned false and EVERY type declaration
   was stripped. The 5-lib foreign-C corpus never surfaced the bug
   because none of those libs use call_indirect through types — all
   their types WERE dead, so stripping them happened to be correct.

   live-type? now counts references with the pure-functional
   count-symbol-refs (no await wrap); this regression test
   verifies dead-type-elim actually distinguishes live from dead
   types.

   G1 A type referenced via `(call_indirect (type $t))` must
       survive wat->vs.
   G2 A type not referenced anywhere must be stripped."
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

(defn- type-forms [form]
  (walk-collect (fn [f] (and (seq? f) (= 'type (first f)))) form))

;; ---------------------------------------------------------------------------
;; G1 — live type: referenced via (call_indirect (type $liveT) …)
;; ---------------------------------------------------------------------------

(def ^:private live-type-wat
  "(module
     (type $liveT (func (param i32) (result i32)))
     (table 1 funcref)
     (func $id (param i32) (result i32) (local.get 0))
     (elem (i32.const 0) $id)
     (func $use (param i32) (result i32)
       (call_indirect (type $liveT) (local.get 0) (i32.const 0))))")

(deftest g1-live-type-preserved
  (testing "(type $liveT …) referenced by call_indirect survives"
    (let [vs-form (p/wat->vs live-type-wat)
          types (type-forms vs-form)]
      (is (pos? (count types))
          (str "expected (wasm/type $liveT …) to survive; got form: " vs-form))
      (let [type-names (mapv (fn [t] (nth t 1 nil)) types)]
        (is (some (fn [nm] (= 'liveT nm)) type-names)
            (str "expected a type named 'liveT; got: " type-names))))))

;; ---------------------------------------------------------------------------
;; G2 — dead type: no reference anywhere
;; ---------------------------------------------------------------------------

(def ^:private dead-type-wat
  "(module
     (type $deadT (func (param i32) (result i32)))
     (func $f (param i32) (result i32) (local.get 0)))")

(deftest g2-dead-type-stripped
  (testing "(type $deadT …) with no reference is stripped"
    (let [vs-form (p/wat->vs dead-type-wat)
          types (type-forms vs-form)
          type-names (mapv (fn [t] (nth t 1 nil)) types)]
      (is (not (some (fn [nm] (= 'deadT nm)) type-names))
          (str "expected no 'deadT type; got: " type-names)))))
