(ns eval-once-test
  "Each number operand is evaluated exactly once. jit_wasm.vs `w5-emit-num-f64` emits a
   non-idempotent operand (e.g. a CALL) once, tee'd into the frame's scratch local, and the FLOAT64
   type-key test and both payload arms read it from there. Re-emitting a CALL operand would RUN it
   twice (measured: `(inc (swap! a inc))` answered 3 with @a 2; Clojure: 2 and 1). Every arm that
   reads a number box-kind-aware goes through it: a test-position < > <= >=, `/`, n-ary + - *,
   unary -, inc/dec. The =, not=, max and value-position compare rows are pinned alongside, so they
   stay right."
  (:require [clojure.test :refer [deftest is testing]]))

;; Six programs: top-level forms over top-level atoms. Each
;; def holds what the program prints.
(def a (atom 0)) (def p1 [(inc (swap! a inc)) @a])
(def b (atom 0)) (def p2 [(+ (swap! b inc) 1) @b])
(def c (atom 0)) (def p3 [(* (swap! c inc) 2) @c])
(def d (atom 0)) (def p4 [(- (swap! d inc)) @d])
(def e (atom 0)) (def p5 (if (< (swap! e inc) 100) @e :not-less))
(def g (atom 0))
(defn cnt [] (swap! g inc) 3)
(def p6 [(loop [i 0] (if (< i (cnt)) (recur (inc i)) i)) @g])

;; the same shapes reached from inside fns: a fixed-arity defn, a multi-arity defn (its own frame)
(def h (atom 0))
(defn cnt-h [] (swap! h inc) 3)
(defn bump [x] (inc (swap! x inc)))
(defn bump-by
  ([x] (inc (swap! x inc)))
  ([x k] (+ (swap! x inc) k)))
(defn plus1 [v] (inc v))

(deftest the-six-programs
  (testing "each prints Clojure's values"
    (is (= [2 1] p1))
    (is (= [2 1] p2))
    (is (= [2 1] p3))
    (is (= [-1 1] p4))
    (is (= 1 p5))
    (is (= [3 4] p6)))
  (testing "each atom was swapped exactly as often as its program says"
    (is (= 1 @a))
    (is (= 1 @b))
    (is (= 1 @c))
    (is (= 1 @d))
    (is (= 1 @e))
    (is (= 4 @g))))

(deftest arith-over-a-call-evaluates-it-once
  (testing "inc / dec"
    (let [x (atom 0)] (is (= 2 (inc (swap! x inc)))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 0 (dec (swap! x inc)))) (is (= 1 @x))))
  (testing "binary and n-ary + - *"
    (let [x (atom 0)] (is (= 2 (+ (swap! x inc) 1))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 4 (+ 1 (swap! x inc) 2))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 0 (- (swap! x inc) 1))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 6 (* 2 (swap! x inc) 3))) (is (= 1 @x))))
  (testing "unary -"
    (let [x (atom 0)] (is (= -1 (- (swap! x inc)))) (is (= 1 @x))))
  (testing "/"
    (let [x (atom 0)] (is (= 1 (/ (swap! x + 4) 4))) (is (= 4 @x))))
  (testing "a FLOAT box read off the scratch"
    (let [x (atom 0.25)] (is (= 1.75 (inc (swap! x + 0.5)))) (is (= 0.75 @x))))
  (testing "through a defn and a multi-arity defn"
    (let [x (atom 0)] (is (= 2 (bump x))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 2 (bump-by x))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 11 (bump-by x 10))) (is (= 1 @x)))))

(deftest a-test-position-compare-evaluates-its-operands-once
  (testing "< > <= >= in an if test"
    (let [x (atom 0)] (is (= 1 (if (< (swap! x inc) 100) @x :no))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 1 (if (> (swap! x inc) 0) @x :no))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 1 (if (<= (swap! x inc) 1) @x :no))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= 1 (if (>= 100 (swap! x inc)) @x :no))) (is (= 1 @x))))
  (testing "a loop test over a call, inside a fn"
    (is (= 3 (loop [i 0] (if (< i (cnt-h)) (recur (inc i)) i))))
    (is (= 4 @h))))

(deftest rows-already-right-stay-right
  (testing "= and not= over a call operand, value and test position"
    (let [x (atom 0)] (is (= true (= (swap! x inc) 1))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= false (not= (swap! x inc) 1))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= :one (if (= (swap! x inc) 1) :one :other))) (is (= 1 @x))))
  (testing "max"
    (let [x (atom 0)] (is (= 1 (max (swap! x inc) 0))) (is (= 1 @x))))
  (testing "a compare in value position"
    (let [x (atom 0)] (is (= true (< (swap! x inc) 100))) (is (= 1 @x)))
    (let [x (atom 0)] (is (= [true 1] [(< (swap! x inc) 100) @x]))))
  (testing "an idempotent operand (a param) keeps its bytes and its value"
    (is (= 42 (plus1 41)))
    (is (= 2.5 (plus1 1.5)))))
