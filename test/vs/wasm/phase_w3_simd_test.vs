(ns phase-w3-simd-test
  "W3.c gate tests — SIMD (v128 + lane families)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.transpile :as tp]))

(defn wat [form] (tp/vs-to-wat form))

(defn contains-all? [s parts]
  (every? (fn [p] (clojure.string/includes? s p)) parts))

;; ===========================================================================
;; Shape binops — one spot-check per shape
;; ===========================================================================

(deftest g9-i32x4-add
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:export true :return :v128}
                    [a :- :v128 b :- :v128]
                    (wasm/i32x4-add a b))))]
    (is (contains-all? w
          ["(param $a v128) (param $b v128) (result v128)"
           "(i32x4.add (local.get $a) (local.get $b))"]))))

(deftest g10-f64x2-mul
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :v128} [a :- :v128 b :- :v128]
                    (wasm/f64x2-mul a b))))]
    (is (contains-all? w ["(f64x2.mul (local.get $a) (local.get $b))"]))))

(deftest g-i8x16-swizzle
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :v128} [a :- :v128 b :- :v128]
                    (wasm/i8x16-swizzle a b))))]
    (is (contains-all? w ["(i8x16.swizzle (local.get $a) (local.get $b))"]))))

(deftest g-f32x4-binops
  ;; pmin, pmax, div all exist on f32x4
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn a {:return :v128} [x :- :v128 y :- :v128] (wasm/f32x4-pmin x y))
                  (wasm/defn b {:return :v128} [x :- :v128 y :- :v128] (wasm/f32x4-pmax x y))
                  (wasm/defn c {:return :v128} [x :- :v128 y :- :v128] (wasm/f32x4-div x y))))]
    (is (contains-all? w ["(f32x4.pmin" "(f32x4.pmax" "(f32x4.div"]))))

;; ===========================================================================
;; Unary ops per shape
;; ===========================================================================

(deftest g-f32x4-sqrt
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :v128} [a :- :v128]
                    (wasm/f32x4-sqrt a))))]
    (is (contains-all? w ["(f32x4.sqrt (local.get $a))"]))))

(deftest g-i32x4-abs-neg
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn a {:return :v128} [x :- :v128] (wasm/i32x4-abs x))
                  (wasm/defn n {:return :v128} [x :- :v128] (wasm/i32x4-neg x))))]
    (is (contains-all? w ["(i32x4.abs" "(i32x4.neg"]))))

(deftest g-i8x16-popcnt-bitmask
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn p {:return :v128} [x :- :v128] (wasm/i8x16-popcnt x))
                  (wasm/defn b {:return :i32}  [x :- :v128] (wasm/i8x16-bitmask x))))]
    (is (contains-all? w ["(i8x16.popcnt" "(i8x16.bitmask"]))))

;; ===========================================================================
;; v128 generic ops
;; ===========================================================================

(deftest g-v128-bitops
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn a {:return :v128} [x :- :v128 y :- :v128] (wasm/v128-and x y))
                  (wasm/defn o {:return :v128} [x :- :v128 y :- :v128] (wasm/v128-or  x y))
                  (wasm/defn x {:return :v128} [p :- :v128 q :- :v128] (wasm/v128-xor p q))
                  (wasm/defn n {:return :v128} [p :- :v128]            (wasm/v128-not p))))]
    (is (contains-all? w ["(v128.and" "(v128.or" "(v128.xor" "(v128.not"]))))

(deftest g-v128-bitselect
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :v128} [a :- :v128 b :- :v128 m :- :v128]
                    (wasm/v128-bitselect a b m))))]
    (is (contains-all? w
          ["(v128.bitselect (local.get $a) (local.get $b) (local.get $m))"]))))

(deftest g-v128-any-true
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :i32} [x :- :v128]
                    (wasm/v128-any-true x))))]
    (is (contains-all? w ["(v128.any_true (local.get $x))"]))))

;; ===========================================================================
;; v128.const, splat, extract/replace-lane, shuffle
;; ===========================================================================

(deftest g8-v128-const-i32x4
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn ones {:return :v128} []
                    (wasm/v128-const :i32x4 [1 2 3 4]))))]
    (is (contains-all? w ["(v128.const i32x4 1 2 3 4)"]))))

(deftest g-v128-const-i8x16
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn v {:return :v128} []
                    (wasm/v128-const :i8x16 [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15]))))]
    (is (contains-all? w
          ["(v128.const i8x16 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15)"]))))

(deftest g-v128-const-wrong-lanes-rejected
  (is (thrown? Exception
        (wat '(wasm/module m
                (wasm/defn f {:return :v128} []
                  (wasm/v128-const :i32x4 [1 2 3])))))))

(deftest g-splat
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :v128} [s :- :i32]
                    (wasm/i32x4-splat s))))]
    (is (contains-all? w ["(i32x4.splat (local.get $s))"]))))

(deftest g-extract-replace-lane
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn x {:return :i32}  [v :- :v128]            (wasm/i32x4-extract-lane 0 v))
                  (wasm/defn s {:return :i32}  [v :- :v128]            (wasm/i8x16-extract-lane-s 3 v))
                  (wasm/defn u {:return :i32}  [v :- :v128]            (wasm/i8x16-extract-lane-u 3 v))
                  (wasm/defn r {:return :v128} [v :- :v128 n :- :i32]  (wasm/i32x4-replace-lane 1 v n))))]
    (is (contains-all? w
          ["(i32x4.extract_lane 0 (local.get $v))"
           "(i8x16.extract_lane_s 3 (local.get $v))"
           "(i8x16.extract_lane_u 3 (local.get $v))"
           "(i32x4.replace_lane 1 (local.get $v) (local.get $n))"]))))

(deftest g-shuffle
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :v128} [a :- :v128 b :- :v128]
                    (wasm/i8x16-shuffle
                      [0 2 4 6 8 10 12 14 16 18 20 22 24 26 28 30]
                      a b))))]
    (is (contains-all? w
          ["(i8x16.shuffle 0 2 4 6 8 10 12 14 16 18 20 22 24 26 28 30 (local.get $a) (local.get $b))"]))))

;; ===========================================================================
;; v128 loads/stores
;; ===========================================================================

(deftest g11-v128-load-store
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn ld {:return :v128} [p :- :i32] (wasm/v128-load p))
                  (wasm/defn st {:return :i32}  [p :- :i32 v :- :v128]
                    (wasm/do (wasm/v128-store p v) 0))))]
    (is (contains-all? w
          ["(v128.load (local.get $p))"
           "(v128.store (local.get $p) (local.get $v))"]))))

(deftest g11b-v128-load-offset-align
  (let [w (wat '(wasm/module m
                  (wasm/memory main 1)
                  (wasm/defn f {:return :v128} [p :- :i32]
                    (wasm/v128-load p :offset 16 :align 16))))]
    (is (contains-all? w ["(v128.load offset=16 align=16 (local.get $p))"]))))

;; ===========================================================================
;; n-ary comparisons — the wall this file hit (w9 work wall-simd-le)
;;
;; g-shuffle's transpile path checks every lane with `(<= 0 i 31)`
;; (transpile.vs:2781). That three-operand `<=` reached the link as a call to
;; the two-operand `less-or-equal` leg and tripped:
;; WALLED(run: form 297 less-or-equal).
;; macros.vs now desugars a comparison off two operands into the pairwise,
;; short-circuiting chain, and arity 1 into Clojure's answer. Pinned here,
;; beside the test that found it: each operator at arities 1-4, a comparison
;; as an `if` test, and the evaluation order — a later operand never runs
;; after a false pair, a middle operand runs once.
;; ===========================================================================

(deftest nary-lt
  (is (= true (< 7)))
  (is (= true (< 1 2)))
  (is (= false (< 2 1)))
  (is (= true (< 1 2 3)))
  (is (= false (< 1 3 2)))
  (is (= false (< 1 1 2)))
  (is (= true (< 1 2 3 4)))
  (is (= false (< 1 2 4 3))))

(deftest nary-le
  (is (= true (<= 7)))
  (is (= true (<= 2 2)))
  (is (= false (<= 3 2)))
  (is (= true (<= 1 2 2)))
  (is (= false (<= 1 3 2)))
  (is (= true (<= 1 1 2 2)))
  (is (= false (<= 1 2 2 1)))
  (is (= true (every? (fn [i] (and (integer? i) (<= 0 i 31))) [0 5 31])))
  (is (= false (every? (fn [i] (and (integer? i) (<= 0 i 31))) [0 32]))))

(deftest nary-gt
  (is (= true (> 7)))
  (is (= true (> 2 1)))
  (is (= false (> 1 2)))
  (is (= true (> 3 2 1)))
  (is (= false (> 3 1 2)))
  (is (= false (> 3 3 1)))
  (is (= true (> 4 3 2 1)))
  (is (= false (> 4 3 1 2))))

(deftest nary-ge
  (is (= true (>= 7)))
  (is (= true (>= 2 2)))
  (is (= false (>= 1 2)))
  (is (= true (>= 3 3 1)))
  (is (= false (>= 3 1 2)))
  (is (= true (>= 4 4 3 3)))
  (is (= false (>= 4 4 3 5))))

(deftest nary-eq
  (is (= true (= 7)))
  (is (= true (= 1 1)))
  (is (= false (= 1 2)))
  (is (= true (= 1 1 1)))
  (is (= false (= 1 1 2)))
  (is (= false (= 2 1 1)))
  (is (= true (= 2 2 2 2)))
  (is (= false (= 2 2 2 3)))
  (is (= true (= [1 2] [1 2] [1 2])))
  (is (= false (= {:a 1} {:a 1} {:a 2}))))

(deftest nary-not-eq
  (is (= false (not= 7)))
  (is (= true (not= 1 2)))
  (is (= false (not= 1 1)))
  (is (= false (not= 1 1 1)))
  (is (= true (not= 1 1 2)))
  (is (= true (not= 1 2 1)))
  (is (= false (not= 3 3 3 3)))
  (is (= true (not= 3 3 3 4))))

(deftest nary-if-test
  (is (= :y (if (< 1 2 3) :y :n)))
  (is (= :n (if (< 1 3 2) :y :n)))
  (is (= :y (if (>= 3 3 1) :y :n)))
  (is (= :y (if (= 1 1 1) :y :n)))
  (is (= :n (if (not= 1 1 1) :y :n)))
  (is (= :y (if (< 1) :y :n))))

(deftest nary-evaluation-order
  (testing "an operand after a false pair never runs"
    (let [hits (atom 0)]
      (is (= false (< 1 0 (do (swap! hits inc) 5))))
      (is (= false (<= 3 2 (do (swap! hits inc) 5) 9)))
      (is (= false (= 1 2 (do (swap! hits inc) 1))))
      (is (= true (not= 1 2 (do (swap! hits inc) 1))))
      (is (= 0 (deref hits)))))
  (testing "an operand that would throw is never reached after a false pair"
    (is (= false (> 1 2 (throw (js/Error. "evaluated after a false pair"))))))
  (testing "a middle operand runs exactly once"
    (let [n (atom 0)]
      (is (= true (< 0 (swap! n inc) 10)))
      (is (= 1 (deref n)))))
  (testing "a lone operand still runs"
    (let [n (atom 0)]
      (is (= true (<= (swap! n inc))))
      (is (= 1 (deref n)))))
  (testing "operands run left to right, up to the first false pair"
    (let [seen (atom [])
          at (fn [k v] (swap! seen conj k) v)]
      (is (= false (< (at :a 1) (at :b 2) (at :c 0) (at :d 5))))
      (is (= [:a :b :c] (deref seen))))))

(let [r (deref *test-results*)]
  (println (str "phase-w3-simd-test: "
                (aget r ":pass") " passed, "
                (aget r ":fail") " failed")))
