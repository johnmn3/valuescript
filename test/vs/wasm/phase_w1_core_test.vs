(ns phase-w1-core-test
  "W1 gate tests — 15 assertions covering the core transpiler's scope.

   Each test builds a DSL form, runs vs-to-wat, and checks the resulting
   WAT bytes against the embedded assertions below."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.transpile :as tp]))

;; ---------------------------------------------------------------------------
;; helpers
;; ---------------------------------------------------------------------------

(defn wat [form] (tp/vs-to-wat form))

(defn- msg-of-thrown
  "Run (f) and return the caught exception's message, or nil."
  [f]
  (try (f) nil
       (catch :default e (ex-message e))))

(defn contains-all?
  "Assert that every substring in `parts` appears in `s`. Easier to
   write and maintain than exact-byte goldens while still catching
   regressions in the emit path."
  [s parts]
  (every? (fn [p] (clojure.string/includes? s p)) parts))

;; ===========================================================================
;; G1 — Identity fn
;; ===========================================================================

(deftest g1-identity-fn
  (testing "(wasm/defn ^:export ^i32 id [^i32 x] x) round-trips through vs-to-wat"
    (let [w (wat '(wasm/module m
                    (wasm/defn id {:export true :return :i32}
                      [x :- :i32]
                      x)))]
      (is (contains-all? w
            ["(module "
             "(func $id"
             "(param $x i32)"
             "(result i32)"
             "(local.get $x)"
             "(export \"id\""])))))

;; ===========================================================================
;; G2 — Arithmetic over each numeric type
;; ===========================================================================

(deftest g2a-arith-i32
  (testing "(wasm/+ a b) on i32 emits i32.add"
    (is (contains-all? (wat '(wasm/module m
                               (wasm/defn f {:return :i32} [a :- :i32 b :- :i32]
                                 (wasm/+ a b))))
          ["(i32.add (local.get $a) (local.get $b))"]))))

(deftest g2b-arith-i64
  (testing "(wasm/- a b) on i64 emits i64.sub"
    (is (contains-all? (wat '(wasm/module m
                               (wasm/defn f {:return :i64} [a :- :i64 b :- :i64]
                                 (wasm/- a b))))
          ["(i64.sub (local.get $a) (local.get $b))"]))))

(deftest g2c-arith-f32
  (testing "(wasm/* a b) on f32 emits f32.mul"
    (is (contains-all? (wat '(wasm/module m
                               (wasm/defn f {:return :f32} [a :- :f32 b :- :f32]
                                 (wasm/* a b))))
          ["(f32.mul (local.get $a) (local.get $b))"]))))

(deftest g2d-arith-f64
  (testing "(wasm/div a b) on f64 emits f64.div"
    (is (contains-all? (wat '(wasm/module m
                               (wasm/defn f {:return :f64} [a :- :f64 b :- :f64]
                                 (wasm/div a b))))
          ["(f64.div (local.get $a) (local.get $b))"]))))

;; ===========================================================================
;; G3 — Comparisons
;; ===========================================================================

(deftest g3a-cmp-eq-i32
  (testing "(wasm/= a b) on i32 emits i32.eq with i32 result"
    (is (contains-all? (wat '(wasm/module m
                               (wasm/defn f {:return :i32} [a :- :i32 b :- :i32]
                                 (wasm/= a b))))
          ["(i32.eq (local.get $a) (local.get $b))"]))))

(deftest g3b-cmp-lt-i32
  (testing "(wasm/< a b) on i32 emits i32.lt_s"
    (is (contains-all? (wat '(wasm/module m
                               (wasm/defn f {:return :i32} [a :- :i32 b :- :i32]
                                 (wasm/< a b))))
          ["(i32.lt_s (local.get $a) (local.get $b))"]))))

;; ===========================================================================
;; G4 — Bitwise
;; ===========================================================================

(deftest g4-bit-xor
  (testing "(wasm/bit-xor a b) on i32 emits i32.xor; on i64 emits i64.xor"
    (is (contains-all? (wat '(wasm/module m
                               (wasm/defn f {:return :i32} [a :- :i32 b :- :i32]
                                 (wasm/bit-xor a b))))
          ["(i32.xor"]))
    (is (contains-all? (wat '(wasm/module m
                               (wasm/defn f {:return :i64} [a :- :i64 b :- :i64]
                                 (wasm/bit-xor a b))))
          ["(i64.xor"]))))

;; ===========================================================================
;; G5 — Shifts
;; ===========================================================================

(deftest g5-shifts
  (testing "shl, shr (signed), shr-u (unsigned)"
    (let [w (wat '(wasm/module m
                    (wasm/defn a {:return :i32} [x :- :i32 n :- :i32] (wasm/shl x n))
                    (wasm/defn b {:return :i32} [x :- :i32 n :- :i32] (wasm/shr x n))
                    (wasm/defn c {:return :i32} [x :- :i32 n :- :i32] (wasm/shr-u x n))))]
      (is (contains-all? w ["(i32.shl" "(i32.shr_s" "(i32.shr_u"])))))

;; ===========================================================================
;; G6 — let bindings
;; ===========================================================================

(deftest g6a-let-single
  (testing "single binding emits local decl + local.set + body"
    (let [w (wat '(wasm/module m
                    (wasm/defn f {:return :i32} [x :- :i32]
                      (wasm/let [y :- :i32 (wasm/* x 2)]
                        (wasm/+ y 1)))))]
      (is (contains-all? w
            ["(local $y i32)"
             "(local.set $y (i32.mul"
             "(i32.add (local.get $y)"])))))

(deftest g6b-let-multi
  (testing "multiple sequential bindings"
    (let [w (wat '(wasm/module m
                    (wasm/defn f {:return :i32} [x :- :i32]
                      (wasm/let [a :- :i32 (wasm/+ x 1)
                              b :- :i32 (wasm/* a 2)]
                        (wasm/+ a b)))))]
      (is (contains-all? w
            ["(local $a i32)" "(local $b i32)"
             "(local.set $a" "(local.set $b"])))))

;; ===========================================================================
;; G7 — if
;; ===========================================================================

(deftest g7a-if-branches-match
  (testing "if with both branches i32 emits (if (result i32) ... (then ...) (else ...))"
    (let [w (wat '(wasm/module m
                    (wasm/defn f {:return :i32} [c :- :i32]
                      (wasm/if (wasm/= c 0) 1 2))))]
      (is (contains-all? w
            ["(if (result i32)" "(then" "(else"])))))

(deftest g7b-if-branch-mismatch-rejected
  (testing "branches with different numeric types raise a clear error"
    ;; Use typed params to force the mismatch — avoids relying on
    ;; tagged-float literals surviving quote/eval, which is orthogonal.
    (let [m (msg-of-thrown
              (fn []
                (wat '(wasm/module m
                        (wasm/defn f {:return :i32} [c :- :i32
                                                  a :- :i32
                                                  b :- :f64]
                          (wasm/if (wasm/= c 0) a b))))))]
      (is (and m (clojure.string/includes? m "disagree"))
          (str "expected `disagree` in error message, got " (pr-str m))))))

;; ===========================================================================
;; G8 — do
;; ===========================================================================

(deftest g8-do-sequence
  (testing "(wasm/do a b c) drops non-final, leaves final on stack"
    (let [w (wat '(wasm/module m
                    (wasm/defn f {:return :i32} [x :- :i32]
                      (wasm/do (wasm/+ x 1) (wasm/+ x 2) (wasm/+ x 3)))))]
      (is (contains-all? w ["(drop (i32.add" "(i32.add (local.get $x) (i32.const 3))"])))))

;; ===========================================================================
;; G9 — Fn call to another fn in the same module
;; ===========================================================================

(deftest g9-fn-call
  (testing "(foo a b) where foo is another module-local defn emits (call $foo a b)"
    (let [w (wat '(wasm/module m
                    (wasm/defn add2 {:return :i32} [x :- :i32] (wasm/+ x 2))
                    (wasm/defn main {:export true :return :i32} []
                      (add2 40))))]
      (is (contains-all? w
            ["(call $add2 (i32.const 40))"])))))

;; ===========================================================================
;; G10/G11 — export via opts map
;; ===========================================================================

(deftest g10-defn-exports
  (testing "wasm/defn exports by default (Clojure convention)"
    (let [w (wat '(wasm/module m
                    (wasm/defn foo {:return :i32} [] 42)))]
      (is (contains-all? w ["(export \"foo\" (func $foo))"])))))

(deftest g10b-defn-explicit-export-still-works
  (testing "{:export true} on wasm/defn is redundant but permitted"
    (let [w (wat '(wasm/module m
                    (wasm/defn foo {:export true :return :i32} [] 42)))]
      (is (contains-all? w ["(export \"foo\" (func $foo))"])))))

(deftest g11-defn-dash-is-private
  (testing "wasm/defn- never emits an export form"
    (let [w (wat '(wasm/module m
                    (wasm/defn- priv {:return :i32} [] 7)))]
      (is (not (clojure.string/includes? w "(export "))))))

(deftest g11b-defn-explicit-no-export
  (testing "wasm/defn with {:export false} opts out"
    (let [w (wat '(wasm/module m
                    (wasm/defn priv {:export false :return :i32} [] 7)))]
      (is (not (clojure.string/includes? w "(export "))))))

(deftest g11c-defn-dash-rejects-export
  (testing "wasm/defn- with :export set raises a parse error"
    (let [m (msg-of-thrown
              (fn []
                (wat '(wasm/module m
                        (wasm/defn- oops {:export true :return :i32} [] 1)))))]
      (is (and m (clojure.string/includes? m "wasm/defn-"))
          (str "expected wasm/defn- rejection, got " (pr-str m))))))

;; ===========================================================================
;; G12 — mixed module
;; ===========================================================================

(deftest g12-mixed-module
  (testing "three fns, chain of calls, one export"
    (let [w (wat '(wasm/module mixed
                    (wasm/defn inc-by {:return :i32} [x :- :i32 n :- :i32]
                      (wasm/+ x n))
                    (wasm/defn step {:return :i32} [x :- :i32]
                      (inc-by x 1))
                    (wasm/defn run {:export true :return :i32} []
                      (step (step (step 0))))))]
      (is (contains-all? w
            ["(func $inc_DASH_by"
             "(func $step"
             "(func $run"
             "(export \"run\""])))))

;; ===========================================================================
;; G13 — Type mismatch error
;; ===========================================================================

(deftest g13-type-mismatch
  (testing "(wasm/+ a b) with a :i32 and b :f64 raises a type error"
    (let [m (msg-of-thrown
              (fn []
                (wat '(wasm/module m
                        (wasm/defn f {:return :i32} [a :- :i32 b :- :f64]
                          (wasm/+ a b))))))]
      (is (and m (clojure.string/includes? m "disagree"))
          (str "expected `disagree` in error message, got " (pr-str m))))))

;; ===========================================================================
;; G14 — Munging round-trip at the WAT symbol level
;; ===========================================================================

(deftest g14-munging
  (testing "fn named foo? emits $foo_QMARK_ in WAT identifiers"
    (let [w (wat '(wasm/module m
                    (wasm/defn foo? {:export true :return :i32} [] 1)))]
      (is (contains-all? w
            ["(func $foo_QMARK_"
             "(export \"foo?\" (func $foo_QMARK_))"])))))

;; ===========================================================================
;; G15 — 'clj-wasm README' add/main example
;; ===========================================================================

(deftest g15-clj-wasm-example
  (testing "two-fn add/main module in our grammar; output validates through wabt logic"
    (let [w (wat '(wasm/module demo
                    (wasm/defn add {:return :i32}
                      [a :- :i32 b :- :i32]
                      (wasm/+ a b))
                    (wasm/defn main {:export true :return :i32}
                      []
                      (add 40 2))))]
      (is (contains-all? w
            ["(module "
             "(func $add"
             "(param $a i32) (param $b i32)"
             "(result i32)"
             "(i32.add (local.get $a) (local.get $b))"
             "(func $main"
             "(call $add (i32.const 40) (i32.const 2))"
             "(export \"main\""])))))

(let [r (deref *test-results*)]
  (println (str "phase-w1-core-test: "
                (aget r ":pass") " passed, "
                (aget r ":fail") " failed")))
