(ns bool-box-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A nil or a boolean the emitter carries RAW (an i32: `not` over a raw operand, a compare, and outside the UNI frame a
;; nil / true / false literal) crossed to a slab offset through box_i32 and read back as the INT 0 or 1 — the INT 0 is
;; truthy: `(println (not 0) (not 1) (not nil) (not false) (not :a))` printed `1 0 true true false`, `(when true
;; (not 0))` returned 1, an 8-parameter defn passed `nil true false` as `0 1 0`, and `(pr-str` of 8 strings`)` printed
;; them unquoted (its `false` readably flag reached prog-h-pr-join as the INT 0). The p667 work (measured on the committed
;; builder 34c7769c) boxes such a value as a boolean (nil as nil)
;; where it crosses — a call argument, a collection element, the tail of a let / do / if: jit_wasm.vs w5-nilbool-kind
;; read by w6-emit-host-operand, w5-emit-as and w5-emit-coll-item, and the wxc frame (runtime_abi.vs wxc-module-for)
;; imports r.bn / r.bb.
;;
;; THIS FILE CANNOT PASS UNTIL A BAKE CARRIES THAT CHANGE — and the (jit_wasm.vs 9d9c16b8: a number is
;; truthy, so `(not 0)` is false). On the committed builder the wxc deftest's `(not <a parameter>)` emits a module
;; wasmtime refuses, so the whole file fails to run; with that deftest left out it reads FAIL, every raw-boolean
;; assertion failing and every compare / predicate / literal control passing (LANE-STATUS-p667.md has the counts).

(deftest not-is-a-boolean-as-a-value
  (is (= [false false true true false] [(not 0) (not 1) (not nil) (not false) (not :a)]))
  (is (= "false false true true false" (str (not 0) " " (not 1) " " (not nil) " " (not false) " " (not :a))))
  (is (false? (not 0)))
  (is (boolean? (not 1)))
  (is (= "false" (pr-str (not 0))))
  (is (true? (not (not 0)))))

(deftest not-of-a-let-bound-number-is-false
  (let [z 0]
    (is (= [false false false false false] [(not z) (not (inc -1)) (not 2.5) (not "s") (not 0)]))))

(deftest compares-and-predicates-were-already-booleans
  (is (= [true false true true true] [(not (= 1 2)) (not (= 1 1)) (= 1 1) (< 1 2) (zero? 0)]))
  (is (true? (= 1 1)))
  (is (false? (< 2 1)))
  (is (= [nil true false] [nil true false])))

(defn- not-zero [] (not 0))
(def not-zero-value (not 0))

(deftest a-defn-and-a-def-hold-a-boolean
  (is (false? (not-zero)))
  (is (false? not-zero-value))
  (is (boolean? not-zero-value)))

(defn- let-tail [] (let [x 1] (not x)))
(defn- do-tail [] (do (str "x") (not 0)))
(defn- if-tail [c] (if c (not 0) (not (not 0))))
(defn- when-tail [c] (when c (not 0)))

(deftest a-boolean-in-a-tail-is-a-boolean
  (is (false? (let-tail)))
  (is (false? (do-tail)))
  (is (false? (if-tail true)))
  (is (true? (if-tail false)))
  (is (false? (when-tail true)))
  (is (nil? (when-tail false))))

;; eight parameters: past the UNI frame's seven, so these are framed by wext (a call by name) and wxc (a body that
;; builds a collection)
(defn- eight-args [a b c d e f g h] (vector (not 0) nil true false))
(defn- eight-if [a b c d e f g h] (if a true false))
(defn- eight-nil [a b c d e f g h] (let [x 1] nil))
(defn- eight-coll [a b c d e f g h] [(not 0) nil true false a])
(defn- eight-not [a b c d e f g h] [(not a) (not b)])

(deftest an-eight-parameter-defn-holds-nil-and-booleans
  (is (= [false nil true false] (eight-args 1 2 3 4 5 6 7 8)))
  (is (true? (eight-if 1 2 3 4 5 6 7 8)))
  (is (false? (eight-if nil 2 3 4 5 6 7 8)))
  (is (nil? (eight-nil 1 2 3 4 5 6 7 8)))
  (is (= [false nil true false 1] (eight-coll 1 2 3 4 5 6 7 8)))
  (is (= [true false] (eight-not nil 2 3 4 5 6 7 8))))

(deftest eight-argument-pr-str-is-readable
  (is (= "\"a\" \"b\" \"c\" \"d\" \"e\" \"f\" \"g\"" (pr-str "a" "b" "c" "d" "e" "f" "g")))
  (is (= "\"a\" \"b\" \"c\" \"d\" \"e\" \"f\" \"g\" \"h\"" (pr-str "a" "b" "c" "d" "e" "f" "g" "h")))
  (is (= "a b c d e f g h" (print-str "a" "b" "c" "d" "e" "f" "g" "h"))))
