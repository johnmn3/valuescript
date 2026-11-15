(ns phase-w2-control-flow-test
  "W2 gate tests — control flow forms.

   Covers the slice of W2 that landed first:
     loop / block / br / br-if / br-table / recur / return /
     set! / unreachable / nop.

   Imports, explicit exports, tables, and call-indirect ship in
   follow-up commits."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.transpile :as tp]))

(defn wat [form] (tp/vs-to-wat form))

(defn contains-all? [s parts]
  (every? (fn [p] (clojure.string/includes? s p)) parts))

(defn- msg-of-thrown [f]
  (try (f) nil
       (catch :default e (ex-message e))))

;; ===========================================================================
;; G1 — loop + br: counter loop returns final acc
;; ===========================================================================

(deftest g1-loop-br-counter
  (let [w (wat '(wasm/module m
                  (wasm/defn sum-to {:export true :return :i32} [n :- :i32]
                    (wasm/let [acc :- :i32 0
                            i   :- :i32 0]
                      (wasm/loop L
                        (wasm/if (wasm/= i n)
                          acc
                          (wasm/do
                            (wasm/set! acc (wasm/+ acc i))
                            (wasm/set! i   (wasm/+ i 1))
                            (wasm/br L))))))))]
    (is (contains-all? w
          ["(loop $L (result i32)"
           "(local.set $acc"
           "(local.set $i"
           "(br $L)"]))))

;; ===========================================================================
;; G2 — loop + recur (recur is (br loop-label) shorthand)
;; ===========================================================================

(deftest g2-loop-recur
  (let [w (wat '(wasm/module m
                  (wasm/defn count-up {:return :i32} [n :- :i32]
                    (wasm/let [i :- :i32 0]
                      (wasm/loop L
                        (wasm/if (wasm/< i n)
                          (wasm/do (wasm/set! i (wasm/+ i 1)) (wasm/recur))
                          i))))))]
    (is (contains-all? w ["(loop $L" "(br $L)"]))))

;; ===========================================================================
;; G3 — loop containing inner block; outer br skips block
;; ===========================================================================

(deftest g3-nested-labels
  (let [w (wat '(wasm/module m
                  (wasm/defn f {:return :i32} [n :- :i32]
                    (wasm/loop L1
                      (wasm/block B1 :- :i32
                        (wasm/if (wasm/= n 0)
                          (wasm/br L1)
                          (wasm/br B1)))))))]
    (is (contains-all? w
          ["(loop $L1 (result i32)"
           "(block $B1 (result i32)"
           "(br $L1)"
           "(br $B1)"]))))

;; ===========================================================================
;; G4 — set! reassigns an in-scope local
;; ===========================================================================

(deftest g4-set!
  (let [w (wat '(wasm/module m
                  (wasm/defn f {:return :i32} [x :- :i32]
                    (wasm/let [y :- :i32 0]
                      (wasm/do
                        (wasm/set! y (wasm/* x 2))
                        y)))))]
    (is (contains-all? w
          ["(local $y i32)"
           "(local.set $y (i32.mul (local.get $x) (i32.const 2)))"
           "(local.get $y)"]))))

(deftest g4b-set!-type-mismatch
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/defn f {:return :i32} [x :- :i32 y :- :f64]
                        (wasm/set! x y))))) )]
    (is (and m (clojure.string/includes? m "mismatch"))
        (str "expected `mismatch` in message, got " (pr-str m)))))

(deftest g4c-set!-unknown-local
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/defn f {:return :i32} [x :- :i32]
                        (wasm/set! not-declared 5))))) )]
    (is (and m (clojure.string/includes? m "unknown local"))
        (str "expected `unknown local` in message, got " (pr-str m)))))

;; ===========================================================================
;; G6 — br-if
;; ===========================================================================

(deftest g6-br-if
  (let [w (wat '(wasm/module m
                  (wasm/defn f {:return :i32} [n :- :i32]
                    (wasm/block OUT :- :i32
                      (wasm/do
                        (wasm/br-if OUT (wasm/= n 0))
                        42)))))]
    (is (contains-all? w
          ["(block $OUT (result i32)"
           "(br_if $OUT (i32.eq (local.get $n) (i32.const 0)))"
           "(i32.const 42)"]))))

(deftest g6b-br-unknown-label
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/defn f {:return :i32} [n :- :i32]
                        (wasm/br bogus))))) )]
    (is (and m (clojure.string/includes? m "unknown label"))
        (str "expected `unknown label`, got " (pr-str m)))))

;; ===========================================================================
;; G7 — br-table (jump table)
;; ===========================================================================

(deftest g7-br-table
  (let [w (wat '(wasm/module m
                  (wasm/defn f {:return :i32} [n :- :i32]
                    (wasm/block A :- :i32
                      (wasm/block B :- :i32
                        (wasm/block C :- :i32
                          (wasm/br-table [A B C] A n)))))))]
    (is (contains-all? w
          ["(br_table $A $B $C $A"]))))

;; ===========================================================================
;; G8 — unreachable, nop
;; ===========================================================================

(deftest g8-unreachable-nop
  (let [w (wat '(wasm/module m
                  (wasm/defn u {:return :i32} [] (wasm/unreachable))
                  (wasm/defn n {:return :i32} [] (wasm/do (wasm/nop) 0))))]
    (is (contains-all? w ["(unreachable)" "(nop)"]))))

;; ===========================================================================
;; G9 — return
;; ===========================================================================

(deftest g9-return
  (let [w (wat '(wasm/module m
                  (wasm/defn f {:return :i32} [n :- :i32]
                    (wasm/if (wasm/= n 0)
                      (wasm/return 42)
                      n))))]
    (is (contains-all? w ["(return (i32.const 42))"]))))

;; ===========================================================================
;; G18 — recur outside loop rejects
;; ===========================================================================

(deftest g18-recur-outside-loop
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/defn f {:return :i32} [] (wasm/recur))))) )]
    (is (and m (clojure.string/includes? m "outside"))
        (str "expected `outside`, got " (pr-str m)))))

;; ===========================================================================
;; W2.b — Imports and explicit exports
;; ===========================================================================

(deftest g10-imports-emit
  (let [w (wat '(wasm/module m
                  (wasm/import env  log  [:i32 :i32] :- :none)
                  (wasm/import math sqrt [:f64]      :- :f64)
                  (wasm/defn run {:export true :return :i32} [x :- :i32] x)))]
    (is (contains-all? w
          ["(import \"env\" \"log\" (func $env_log (param i32) (param i32)))"
           "(import \"math\" \"sqrt\" (func $math_sqrt (param f64) (result f64)))"]))))

(deftest g11-import-call-site-resolution
  (let [w (wat '(wasm/module m
                  (wasm/import env log [:i32] :- :none)
                  (wasm/defn run {:export true :return :i32} [x :- :i32]
                    (wasm/do (env/log x) x))))]
    (is (contains-all? w
          ["(call $env_log (local.get $x))"]))))

(deftest g12-import-void-does-not-drop
  (let [w (wat '(wasm/module m
                  (wasm/import env log [:i32] :- :none)
                  (wasm/defn run {:return :i32} [x :- :i32]
                    (wasm/do (env/log x) 0))))]
    ;; The (env/log x) call in non-final position must NOT be
    ;; wrapped in (drop ...) — it's void, drop would trap.
    (is (not (clojure.string/includes? w "(drop (call $env_log")))))

(deftest g13-explicit-export-custom-name
  (let [w (wat '(wasm/module m
                  (wasm/defn internal-add {:return :i32} [a :- :i32 b :- :i32]
                    (wasm/+ a b))
                  (wasm/export "public-add" internal-add)))]
    (is (contains-all? w
          ["(export \"public-add\" (func $internal_DASH_add))"]))))

;; ===========================================================================
;; W2.c — Tables, call-indirect, type aliases
;; ===========================================================================

(deftest g14-table-elem-call-indirect
  (let [w (wat '(wasm/module m
                  (wasm/type TBinOp [:i32 :i32] :- :i32)
                  (wasm/defn add-fn {:return :i32} [a :- :i32 b :- :i32] (wasm/+ a b))
                  (wasm/defn sub-fn {:return :i32} [a :- :i32 b :- :i32] (wasm/- a b))
                  (wasm/table fns 2 :funcref)
                  (wasm/elem fns [add-fn sub-fn])
                  (wasm/defn dispatch {:export true :return :i32}
                    [idx :- :i32 a :- :i32 b :- :i32]
                    (wasm/call-indirect fns TBinOp idx a b))))]
    (is (contains-all? w
          ["(type $TBinOp (func (param i32) (param i32) (result i32)))"
           "(table $fns 2 funcref)"
           "(elem (i32.const 0) $add_DASH_fn $sub_DASH_fn)"
           "(call_indirect (type $TBinOp) (local.get $a) (local.get $b) (local.get $idx))"]))))

(deftest g15-unknown-type-rejects
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/table fns 1 :funcref)
                      (wasm/defn f {:return :i32} []
                        (wasm/call-indirect fns NoSuchType 0))))) )]
    (is (and m (clojure.string/includes? m "unknown type"))
        (str "expected `unknown type`, got " (pr-str m)))))

(deftest g15b-call-indirect-arity
  (let [m (msg-of-thrown
            (fn []
              (wat '(wasm/module m
                      (wasm/type T [:i32] :- :i32)
                      (wasm/table fns 1 :funcref)
                      (wasm/defn f {:return :i32} []
                        (wasm/call-indirect fns T 0 99 100))))) )]
    (is (and m (clojure.string/includes? m "arity"))
        (str "expected `arity`, got " (pr-str m)))))

(let [r (deref *test-results*)]
  (println (str "phase-w2-control-flow-test: "
                (aget r ":pass") " passed, "
                (aget r ":fail") " failed")))
