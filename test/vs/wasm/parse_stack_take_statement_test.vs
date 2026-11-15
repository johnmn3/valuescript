(ns parse-stack-take-statement-test
  "vs.wasm.parse stack-take: a statement wasm2wat leaves ABOVE the values an instruction takes — the shape eve's
   generated modules carry (eve-residence-unfuck: eve.hamt-util/accumulate-512 and merge-accs, read in a stack-style
   sequence). A value pure past the statement takes the statement before it; any other value of a nameable type is set
   aside in a temp first, so the instructions run in their order."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.parse :as p]
            [vs.wasm.transpile :as tp]))

(defn- index-of [s x] (clojure.string/index-of s x))

;; the statement here is a store, so it is no part of the set-all! run (a `(local.set $t v)` heading the run is
;; wasm2wat's spelling of the run itself — seq->vs*'s folded run, not this shape)
(def pure-wat
  "(module (memory 1) (func $f (param $p0 i32) (result i32) (local $a i32) (local $b i32)
     (local.get $p0) (i32.const 7) (i32.store (i32.const 0) (i32.const 8)) (local.set $b) (local.set $a)
     (i32.add (local.get $a) (local.get $b))))")

(def temp-wat
  "(module (memory 1) (func $g (result i32) (i32.const 5))
     (func $f (param $p0 i32) (result i32) (local $a i32) (local $b i32)
     (local.get $p0) (call $g) (i32.store (i32.const 0) (i32.const 8)) (local.set $b) (local.set $a)
     (i32.add (local.get $a) (local.get $b))))")

(deftest a-statement-above-a-pure-value
  (testing "the store runs before the constant it sits above, the constant still the run's second value: no temp"
    (let [m (p/wat->vs pure-wat)
          s (pr-str m)
          w (tp/vs-to-wat m)]
      (is (clojure.string/includes? s "(set-all! [a b] x (do (i32-store 0 8) 7))"))
      (is (not (clojure.string/includes? s "stk_tmp")))
      (is (< (index-of w "(local.get $x)") (index-of w "i32.store") (index-of w "(i32.const 7)"))))))

(deftest a-statement-above-a-call
  (testing "the call's value goes to a temp first: $g is called before the store, as the WAT ran them"
    (let [m (p/wat->vs temp-wat)
          s (pr-str m)
          w (tp/vs-to-wat m)]
      (is (clojure.string/includes? s "(do (set! stk_tmp0 (g)) (i32-store 0 8) stk_tmp0)"))
      (is (clojure.string/includes? w "(local $stk_tmp0 i32)"))
      (is (< (index-of w "(call $g)") (index-of w "i32.store") (index-of w "(local.get $stk_tmp0)"))))))
