(ns vs.jit-backend-closure-width-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]])
  (:refer-clojure :exclude [aget]))

;; L12 C7 (NF2 / JIT-03 family) — every closure shape compiles to a module `wasm-validate` accepts, and answers.
;;
;; Plan: the L12 plan C7. An immediately-applied 0-param fn literal that captures
;; five or more outer locals reached `w5-emit-mkclo`'s `capc > 4` gap (the u.C0..u.C4 import family spans four captures);
;; the audit saw the same shape emit a module wasmtime refuses ("type mismatch: expected f64, found i32").
;;
;; MEASURED on the landed builder (integration 49be59d30, 2026-10-14), `vs -e` leg:
;;   (let [a 1 b 2 c 3 d 4 e 5] ((fn [] (+ a b c d e))))  -> rc 77, "V 0 0 2913 vs.jit-wasm/emit-gap"
;; so this file WALLS on the landed builder (the compile gap ends the process before a report). On chain18's gen2 (c66ea817b) the same
;; form is compile rc 0 and an INVALID module (round 5 measurement, below): either way the file walls until the producers land.
;;
;; The gate line of the plan (compile every jit_ test to a module and `wasm-validate` it) is
;; probe-validate-jit-tests.sh in this directory.

(deftest closure-width-5
  (is (= 15 (let [a 1 b 2 c 3 d 4 e 5] ((fn [] (+ a b c d e)))))))

(deftest closure-width-6
  (is (= 21 (let [a 1 b 2 c 3 d 4 e 5 f 6] ((fn [] (+ a b c d e f)))))))

(deftest closure-width-8
  (is (= 36 (let [a 1 b 2 c 3 d 4 e 5 f 6 g 7 h 8] ((fn [] (+ a b c d e f g h)))))))

(deftest closure-width-12
  (is (= 78 (let [a 1 b 2 c 3 d 4 e 5 f 6 g 7 h 8 i 9 j 10 k 11 l 12]
              ((fn [] (+ a b c d e f g h i j k l)))))))

(deftest closure-width-16
  (is (= 136 (let [a 1 b 2 c 3 d 4 e 5 f 6 g 7 h 8 i 9 j 10 k 11 l 12 m 13 n 14 o 15 p 16]
               ((fn [] (+ a b c d e f g h i j k l m n o p)))))))

;; ── round 5 (B1, the audit's C7 residual): every SPELLING of the shape ───────────────────────────────────────────────
;; Round 2 made the plain `fn` spelling a let (analyzer.vs iife-let-form), so the five cases above stopped forming a closure at
;; all. The shape itself -- an immediately-applied closure of five or more captures -- is still written in ways the rewrite
;; does not take (`fn*`, a name, a map / set literal anywhere in the body, `clojure.core/fn`, a rest param, a destructuring
;; param, a loop with `recur` in the body): those keep the closure, which program-runtime sv_pack packs
;; (`((let [pk (vector a b c d e)] (fn [] ... (nth pk i) ...)))`). MEASURED 2026-10-14, the audit (round 2/2b, c15 gen2 + the
;; analyzer members) and again here on chain18's gen2 (c66ea817b): compile rc 0, `wasm-validate`: "type mismatch in local.set,
;; expected [f64] but got [i32]" -- the frame declared no local for pk (jit_wasm.vs w5-collect-pairs scanned a call's args and
;; not its callee, the let), so pk's slot fell on the frame's f64 scratch. Each row below is one of those spellings; a `vs test`
;; run refuses an invalid module (WALLED invalid module) so this file is also the permanent validity pin of the shape.
(deftest closure-spelling-fn-star
  (is (= 15 (let [a 1 b 2 c 3 d 4 e 5] ((fn* [] (+ a b c d e)))))))

(deftest closure-spelling-named-fn
  (is (= 15 (let [a 1 b 2 c 3 d 4 e 5] ((fn nm [] (+ a b c d e)))))))

(deftest closure-spelling-qualified-fn
  (is (= 15 (let [a 1 b 2 c 3 d 4 e 5] ((clojure.core/fn [] (+ a b c d e)))))))

(deftest closure-spelling-map-literal-body
  (is (= {:a 1 :b 2 :c 3 :d 4 :e 5} (let [a 1 b 2 c 3 d 4 e 5] ((fn [] {:a a :b b :c c :d d :e e}))))))

(deftest closure-spelling-set-literal-body
  (is (= #{1 2 3 4 5} (let [a 1 b 2 c 3 d 4 e 5] ((fn [] #{a b c d e}))))))

(deftest closure-spelling-vector-with-map-body
  (is (= [1 2 3 4 5 {:k 1}] (let [a 1 b 2 c 3 d 4 e 5] ((fn [] [a b c d e {:k 1}]))))))

(deftest closure-spelling-recur-body
  (is (= 18 (let [a 1 b 2 c 3 d 4 e 5]
              ((fn [] (loop [i 0 acc 0] (if (< i 3) (recur (inc i) (+ acc a)) (+ acc a b c d e)))))))))

(deftest closure-spelling-rest-param
  (is (= 17 (let [a 1 b 2 c 3 d 4 e 5] ((fn [& r] (+ a b c d e (count r))) 8 9)))))

(deftest closure-spelling-destructuring-param
  (is (= 45 (let [a 1 b 2 c 3 d 4 e 5] ((fn [[x y]] (+ x y a b c d e)) [10 20])))))

(deftest closure-spelling-inside-a-defn
  (is (= 15 (let [f (fn [a b c d e] ((fn* [] (+ a b c d e))))] (f 1 2 3 4 5)))))

(deftest closure-spelling-one-param-guard
  (is (= 25 (let [a 1 b 2 c 3 d 4 e 5] ((fn [x] (+ x a b c d e)) 10)))))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-closure-width-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
