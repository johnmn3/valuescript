;; rung_door_long_test.vs — c-speed Unit 1, F3f. The fold of (nil? v) / (reduced? v) over a number the rung types
;; (jit_wasm.vs w5-rung-nilfold?) is a TEST-position rule: an `if` on it takes the else branch with no call. In value position
;; (a let binding, an argument, a fn's answer) the call stays the row's, whose answer is the canonical false — never the
;; integer 0 a raw fused 0 would box as (w5-nilbool-node? does not stamp the fold). The review of F3-rung-rules (2026-11-06)
;; named these cases.
;; THE DOOR (the second half, PLAN.md §3 Unit 1's cases for this file): `(long x)` — and a `^long` parameter hint's conversion — over
;; a value the rung does not class long (jit_wasm.vs w5-emit-rung-long-door, vs.wasm.backend d-rung-long-door) tests the box once:
;; a Long in i32 is unboxed in place, anything else goes through the num-long row by name, whose truncation, range check and
;; exception are the tower's. Long, Long past i32, Double, nil, BigInt (in and out of range), Ratio, a non-number and the long
;; extremes, through a destructured binding (vector and map) in a numeric frame; every answer equals the same arithmetic written
;; with no frame and no destructuring (door-ref), and Clojure's. MEASURED (2026-11-06, the pair before Unit 1): (long 2.7) 2 ·
;; (long -2.7) -2 · (long 5N) 5 · (long 7/2) 3 · (long -7/2) -3 · (long nil) NullPointerException · (long 100000000000000000000N)
;; IllegalArgumentException · (long "x") ClassCastException · (long 1e30) IllegalArgumentException; a ^long parameter given 2.5,
;; 5N, 7/2, nil, 4: 2, 5, 3, NullPointerException, 4. Since type-system unit N (2026-12-11) (long 1e30) saturates at
;; Long/MAX_VALUE and a long + past the range wraps: the two rows that pinned those throws are restated below.
(ns rung-door-long-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn hinted-nil? [^long a] (nil? a))
(defn nil-let [n] (loop [i 0] (if (< i n) (recur (inc i)) (let [b (nil? i)] b))))
(defn reduced-acc [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) (reduced? acc))))
(defn as-args [n] (loop [i 0] (if (< i n) (recur (inc i)) (vector (nil? i) (reduced? i)))))
(defn in-test [n] (loop [i 0 c 0] (if (< i n) (recur (inc i) (if (nil? i) c (inc c))) c)))
(defn red-test [n] (loop [i 0 acc 0] (if (reduced? acc) :stopped (if (< i n) (recur (inc i) (+ acc i)) acc))))

(deftest nil-and-reduced-in-value-position-answer-false
  (is (false? (hinted-nil? 7)))
  (is (= "false" (str (hinted-nil? 7))))
  (is (false? (nil-let 3)))
  (is (= "false" (str (nil-let 3))))
  (is (false? (reduced-acc 4)))
  (is (= "false" (str (reduced-acc 4))))
  (is (= [false false] (as-args 2)))
  (is (= "[false false]" (str (as-args 2)))))

(deftest nil-and-reduced-in-test-position-fold
  (testing "the folded test takes the else branch"
    (is (= 5 (in-test 5)))
    (is (= 10 (red-test 5)))))

;; ── THE DOOR ─────────────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn door-sum [v n] (let [[a b] v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long a) (long b))) acc))))
(defn door-sum-map [m n] (let [{:keys [a b]} m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (long a) (long b))) acc))))
(defn door-ref [v n] (* n (+ (long (nth v 0)) (long (nth v 1)))))     ;; the same arithmetic: no loop frame, no destructuring
(defn hinted-sum [^long x n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc x)) acc)))

(deftest the-long-door-answers-as-unguarded-code
  (doseq [[v n want] [[[3 4] 3 21]
                      [[5000000000 1] 2 10000000002]           ;; a Long past i32: the num-long row, not the in-place unbox
                      [[-9223372036854775808 0] 1 -9223372036854775808]
                      [[2.7 -2.7] 3 0]                          ;; a Double truncates toward zero
                      [[2.7 1.2] 3 9]
                      [[5N 6N] 2 22]                            ;; a BigInt in range
                      [[7/2 -7/2] 2 0]                          ;; a Ratio truncates toward zero
                      [[7/2 1] 2 8]]]
    (testing (pr-str v)
      (is (= want (door-sum v n)) "vector destructuring")
      (is (= want (door-sum-map {:a (nth v 0) :b (nth v 1)} n)) "map destructuring")
      (is (= (door-ref v n) (door-sum v n)) "equal to the unguarded code")))
  (testing "the tower's exceptions, through the door"
    (is (thrown? NullPointerException (door-sum [nil 1] 1)))
    (is (thrown? NullPointerException (door-sum-map {:b 1} 1)) "a missing key destructures to nil")
    (is (thrown? IllegalArgumentException (door-sum [100000000000000000000N 1] 1)) "a BigInt out of range")
    (is (thrown? ClassCastException (door-sum ["x" 1] 1)))
    ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, D3; John's ruling, 2026-12-11): (long 1e30)
    ;; saturates at Long/MAX_VALUE (i64.trunc_sat_f64_s) where it refused, and past the door the + wraps — or throws
    ;; "long overflow" in a program compiled with --long-overflow throw. Before: IllegalArgumentException for the
    ;; Double, ArithmeticException for the sum
    (let [d1 (fn [wrapped] (if (= :throw (vs.core/long-overflow-mode)) "long overflow" wrapped))
          omsg (fn [f] (try (f) (catch ArithmeticException e (ex-message e))))]
      (is (= 9223372036854775807 (door-sum [1e30 0] 1)) "a Double out of range saturates")
      (is (= (d1 -9223372036854775808) (omsg #(door-sum [1e30 1] 1))) "MAX + 1")
      (is (= (d1 -9223372036854775808) (omsg #(door-sum [9223372036854775807 1] 1))) "past the door the + answers as + does"))
    (is (= 0 (door-sum [nil 1] 0)) "no iteration: no (long nil)")))

(deftest a-long-hint-is-the-same-door
  (is (= 12 (hinted-sum 4 3)))
  (is (= 15000000000 (hinted-sum 5000000000 3)))
  (is (= 6 (hinted-sum 2.5 3)))
  (is (= 15 (hinted-sum 5N 3)))
  (is (= 9 (hinted-sum 7/2 3)))
  (is (thrown? NullPointerException (hinted-sum nil 3))))
