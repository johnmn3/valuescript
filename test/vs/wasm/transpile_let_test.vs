(ns transpile-let-test
  "What vs.wasm.transpile writes for a wasm/let: a value that holds a let itself, and a zero.

   A let's zero is not written where the local still holds the 0 it started with. Until 2026-12-26 it was never written,
   so in a loop the local kept what the turn before had left (`turns` below gave 15 for 4, by node, where 12 is right),
   and a let inside another let's value named a local the fn did not declare (wabt: undefined local variable)."
  (:require [clojure.test :refer [deftest is]]
            [vs.wasm.parse :as p]
            [vs.wasm.transpile :as tp]))

(defn- wat [defn-form] (tp/vs-to-wat (list 'wasm/module defn-form)))

(deftest a-zero-in-a-loop-is-set-at-every-turn
  (is (= (str "(module (func $turns (param $n i32) (result i32) (local $i i32) (local $s i32) (local $k i32) "
              "(loop $outer (local.set $k (i32.const 0)) "
              "(loop $inner (local.set $s (i32.add (local.get $s) (local.get $k))) (local.set $k (i32.add (local.get $k) (i32.const 1))) "
              "(br_if $inner (i32.lt_s (local.get $k) (i32.const 3)))) "
              "(local.set $i (i32.add (local.get $i) (i32.const 1))) (br_if $outer (i32.lt_s (local.get $i) (local.get $n)))) "
              "(local.get $s)) (export \"turns\" (func $turns)))")
         (wat '(wasm/defn turns [n :- :i32]
                 (wasm/let [i 0 s 0]
                   (wasm/loop outer
                     (wasm/let [k 0]
                       (wasm/loop inner (wasm/set! s (wasm/+ s k)) (wasm/set! k (wasm/+ k 1)) (wasm/br-if inner (wasm/< k 3))))
                     (wasm/set! i (wasm/+ i 1))
                     (wasm/br-if outer (wasm/< i n)))
                   s))))))

(deftest a-zero-is-set-where-another-let-has-the-name
  (is (= (str "(module (func $f (param $n i32) (result i32) (local $k i32) (local.set $k (i32.const 3)) (drop (i32.add (local.get $k) (local.get $n))) "
              "(block (result i32) (local.set $k (i32.const 0)) (i32.add (local.get $k) (local.get $n)))) (export \"f\" (func $f)))")
         (wat '(wasm/defn f [n :- :i32]
                 (wasm/let [k 3] (wasm/drop (wasm/+ k n)))
                 (wasm/let [k 0] (wasm/+ k n)))))))

(deftest a-zero-the-local-still-holds-is-not-written
  ;; the only let of its name, in no loop: the text every kernel module has today
  (is (= "(module (func $f (param $n i32) (result i32) (local $k i32) (i32.add (local.get $k) (local.get $n))) (export \"f\" (func $f)))"
         (wat '(wasm/defn f [n :- :i32] (wasm/let [k 0] (wasm/+ k n)))))))

(deftest a-zero-overwritten-by-the-next-form-is-not-written
  (is (= "(module (func $f (param $n i32) (local $k i32) (loop $lp (local.set $k (local.get $n)) (br_if $lp (local.get $k)))) (export \"f\" (func $f)))"
         (wat '(wasm/defn f {:return :none} [n :- :i32] (wasm/loop lp (wasm/let [k 0] (wasm/set! k n) (wasm/br-if lp k)))))))
  ;; but it is where that form reads it
  (is (= (str "(module (func $f (param $n i32) (local $k i32) (loop $lp (local.set $k (i32.const 0)) (local.set $k (i32.add (local.get $k) (local.get $n))) "
              "(br_if $lp (local.get $k)))) (export \"f\" (func $f)))")
         (wat '(wasm/defn f {:return :none} [n :- :i32] (wasm/loop lp (wasm/let [k 0] (wasm/set! k (wasm/+ k n)) (wasm/br-if lp k))))))))

(deftest a-let-in-a-lets-value-has-its-local-declared
  (is (= (str "(module (func $f (param $n i32) (result i32) (local $a i32) (local $b i32) (block (result i32) "
              "(local.set $a (block (result i32) (local.set $b (local.get $n)) (i32.add (local.get $b) (i32.const 1)))) (local.get $a))) (export \"f\" (func $f)))")
         (wat '(wasm/defn f [n :- :i32] (wasm/let [a (wasm/let [b n] (wasm/+ b 1))] a))))))

(deftest a-zero-that-stands-over-every-other-let-of-its-name-is-not-written
  (let [text (str "(module (func $f (param $n i32) (result i32) (local $k i32) (local.set $k (local.get $n)) "
                  "(i32.add (local.get $k) (i32.const 1))) (export \"f\" (func $f)))")]
    (is (= text (wat '(wasm/defn f [n :- :i32] (wasm/let [k 0] (wasm/do (wasm/set! k n) (wasm/+ k 1))))))))
  ;; the outer let runs first: its local holds the 0 it started with, and the loop's sets are the inner let's
  (let [text (str "(module (func $f (param $n i32) (result i32) (local $k i32) (loop $L (result i32) (if (result i32) "
                  "(i32.eq (local.get $k) (local.get $n)) (then (local.get $k)) (else (local.set $k (i32.add (local.get $k) (i32.const 1))) "
                  "(br $L))))) (export \"f\" (func $f)))")]
    (is (= text (wat '(wasm/defn f [n :- :i32]
                        (wasm/let [k 0]
                          (wasm/loop L (wasm/if (wasm/= k n) k (wasm/let [k (wasm/+ k 1)] (wasm/br L)))))))))
    ;; so a text read by wat->vs and written again is the same text, however often (until 2026-12-29 each round
    ;; wrote one more (local.set $k (i32.const 0)))
    (is (= text (tp/vs-to-wat (p/wat->vs text))))
    (is (= text (tp/vs-to-wat (p/wat->vs (tp/vs-to-wat (p/wat->vs text))))))))

(deftest a-zero-after-another-let-of-its-name-is-written-though-more-follow
  ;; the second of three: the first left 3 in the local
  (is (= (str "(module (func $f (param $n i32) (result i32) (local $k i32) (local.set $k (i32.const 3)) (drop (i32.add (local.get $k) (local.get $n))) "
              "(block (result i32) (local.set $k (i32.const 0)) (drop (i32.add (local.get $k) (local.get $n))) "
              "(block (result i32) (local.set $k (i32.const 5)) (i32.add (local.get $k) (local.get $n))))) (export \"f\" (func $f)))")
         (wat '(wasm/defn f [n :- :i32]
                 (wasm/let [k 3] (wasm/drop (wasm/+ k n)))
                 (wasm/let [k 0] (wasm/drop (wasm/+ k n)) (wasm/let [k 5] (wasm/+ k n))))))))
