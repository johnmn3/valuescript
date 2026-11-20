;; rung_minmax_test.vs — c-speed Unit 1, F3d: THE MIN / MAX IN THE RUNG (jit_wasm.vs w5-emit-rung-minmax, op 65 num-min / 66 num-max;
;; vs.wasm.backend d-rung-minmax; PLAN.md §2.C F3d, §3 Unit 1 tests). (min a b) / (max a b) over two longs the rung proves is one
;; i64 compare and a select; a Double operand keeps the num-min / num-max call (its NaN rule), and so do 1 and 3 arguments.
;; Every row sits in a loop frame, so the min / max is emitted on the rung where its operands are longs. Expected values are
;; Clojure's (clojure.lang.Numbers: a mixed long / double min or max answers the chosen operand with its own type, and NaN wins).
;; MEASURED (2026-11-06, the pair before Unit 1, top level): (min 1 2.0) 1 · (max 1 2.0) 2.0 · (min 1.0 2) 1.0 · (max 1.0 2) 2 ·
;; (min 2 2.0) 2.0 · (max 2 2.0) 2.0 · (min 5) 5 · (min 3 1 2) 1 · (max 3 1 2) 3; NaN from (min 1.0 ##NaN), (min ##NaN 1.0),
;; (min 1 ##NaN), (max ##NaN 3), (max 3 ##NaN).
(ns rung-minmax-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ── two longs: the select ───────────────────────────────────────────────────────────────────────────────────────────────
(defn min-run [n] (loop [i 0 m 1000] (if (< i n) (recur (inc i) (min m (- 50 (* i 7)))) m)))
(defn max-run [n] (loop [i 0 m -1000] (if (< i n) (recur (inc i) (max m (- 50 (* i 7)))) m)))
;; both operands, both orders: (+ (* 1000 (min a b)) (max a b))
(defn min-max-mix [a b] (loop [i 0 acc 0] (if (< i 1) (recur (inc i) (+ (* 1000 (min a b)) (max a b))) acc)))
;; the operand order is the program's: each operand evaluated once, left to right
(defn min-effects [n] (let [log (atom [])]
                        (loop [i 0 acc 0]
                          (if (< i n)
                            (recur (inc i) (+ acc (min (do (swap! log conj [:a i]) i) (do (swap! log conj [:b i]) (- 3 i)))))
                            [acc @log]))))
;; the long extremes
(defn min-extreme [] (loop [i 0 m 9223372036854775807] (if (< i 2) (recur (inc i) (min m (if (= i 0) -9223372036854775808 0))) m)))
(defn max-extreme [] (loop [i 0 m -9223372036854775808] (if (< i 2) (recur (inc i) (max m (if (= i 0) 9223372036854775807 0))) m)))

(deftest two-longs
  (is (= -13 (min-run 10)) "50 43 … -13")
  (is (= 1000 (min-run 0)))
  (is (= 50 (max-run 10)))
  (is (= -1000 (max-run 0)))
  (is (= 3007 (min-max-mix 3 7)))
  (is (= 3007 (min-max-mix 7 3)))
  (is (= -5005 (min-max-mix -5 -5)) "equal longs")
  (is (= -6993 (min-max-mix -7 7)))
  (is (= 5000001000 (min-max-mix 5000000000 1)) "a Long past i32: the parameter edge's boxed body, the same answer")
  (is (= [2 [[:a 0] [:b 0] [:a 1] [:b 1] [:a 2] [:b 2]]] (min-effects 3)) "min(0,3) + min(1,2) + min(2,1) = 0 + 1 + 1")
  (is (= -9223372036854775808 (min-extreme)))
  (is (= 9223372036854775807 (max-extreme))))

;; ── a Double operand keeps the call ─────────────────────────────────────────────────────────────────────────────────────
(defn min-at-exit [a b n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) (min a b))))
(defn max-at-exit [a b n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) (max a b))))
(defn min-with-dbl [n] (loop [i 0 m 100] (if (< i n) (recur (inc i) (min m 2.5)) m)))
(defn min-nan [x n] (loop [i 0 m 1.0] (if (< i n) (recur (inc i) (min m x)) m)))
(defn max-nan [x n] (loop [i 0 m 1] (if (< i n) (recur (inc i) (max m x)) m)))

(deftest a-double-keeps-the-call
  (testing "mixed long / double: the chosen operand, its own type"
    (is (= 1 (min-at-exit 1 2.0 3)))
    (is (integer? (min-at-exit 1 2.0 3)))
    (is (= 2.0 (max-at-exit 1 2.0 3)))
    (is (float? (max-at-exit 1 2.0 3)))
    (is (= 1.0 (min-at-exit 1.0 2 3)))
    (is (float? (min-at-exit 1.0 2 3)))
    (is (= 2 (max-at-exit 1.0 2 3)))
    (is (integer? (max-at-exit 1.0 2 3)))
    (is (float? (min-at-exit 2 2.0 3)) "equal: the second operand")
    (is (float? (max-at-exit 2 2.0 3))))
  (is (= 2.5 (min-with-dbl 3)))
  (is (= 100 (min-with-dbl 0)))
  (testing "NaN wins"
    (is (NaN? (min-nan ##NaN 2)))
    (is (NaN? (max-nan ##NaN 2)))
    (is (NaN? (min-at-exit 1 ##NaN 2)))
    (is (NaN? (min-at-exit ##NaN 1 2)))
    (is (NaN? (max-at-exit 3 ##NaN 2)))
    (is (NaN? (max-at-exit ##NaN 3 2)))
    (is (= 1.0 (min-nan 5.0 0)) "no iteration: no NaN")))

;; ── 1 and 3 arguments stay calls ─────────────────────────────────────────────────────────────────────────────────────────
(defn min1 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (min i))) acc)))
(defn max1 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (max i))) acc)))
(defn min3 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (min i 3 (- 10 i)))) acc)))
(defn max3 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (max i 3 (- 10 i)))) acc)))

(deftest one-and-three-arguments
  (is (= 10 (min1 5)))
  (is (= 10 (max1 5)))
  (is (= 21 (min3 10)) "0 1 2 3 3 3 3 3 2 1")
  (is (= 75 (max3 10)) "10 9 8 7 6 5 6 7 8 9"))
