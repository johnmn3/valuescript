;; gaps: TS-U2.7
(ns u2-answers-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §2.3): through a typed entry, a guarded carry and
   the generic path alike, the answers are PLAN §3a's. John, 2026-12-11, verbatim: \"we'll default to wasm number
   semantics, then clojure number semantics, then cljs semantics\".
   - Long + - * inc dec are the bare i64 instructions: they wrap, as unchecked-* do, and throw nothing. Checked
     arithmetic is asked for by name, and +' promotes.
   - quot and rem are i64.div_s / rem_s; division by zero surfaces as ArithmeticException.
   - Where wasm has no answer, Clojure's: integer / answers by value (a Long when it divides, else a Ratio, and Ratio
     sums answer a BigInt when whole); max / min answer the winning operand in its own type; an integral Double stays a
     Double; = keeps the categories apart where == does not.
   quot / rem of Long/MIN_VALUE by -1 is not pinned here (the spec's §7 Q6: wasm traps, JVM Clojure answers MIN and 0).
   The callees are self-recursive by name, so the call is a call (u2_call_edge_test.vs's note).
   Red today: + * inc on longs throw on overflow on every path (jit_wasm.vs w5-emit-long-checked's overflow arm, and the
   tower's rows), and no typed entry exists. long-arithmetic-wraps turns green with unit N's §3a ops; the other rows
   pin answers that the typed paths must keep."
  (:require [clojure.test :refer [deftest is testing]]))

(defn add-k [x k] (if (<= k 0) x (add-k (+ x 1) (dec k))))
(defn inc-k [x k] (if (<= k 0) x (inc-k (inc x) (dec k))))
(defn sq-k [x k] (if (<= k 0) x (sq-k (* x x) (dec k))))
(defn uadd-k [x k] (if (<= k 0) x (uadd-k (unchecked-add x 1) (dec k))))
(defn addp-k [x k] (if (<= k 0) x (addp-k (+' x 1) (dec k))))
(defn halve [x y] (if (zero? y) 0 (/ x y)))
(defn halves [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (+ acc (halve i 2))) acc)))
(defn vsum [v] (loop [i 0 acc 0] (if (< i (count v)) (recur (inc i) (+ acc (nth v i))) acc)))
(defn mx [a b] (max a b))
(defn mn [a b] (min a b))
(defn q [a b] (quot a b))
(defn same? [a b] (= a b))
(defn num-eq? [a b] (== a b))

(deftest long-arithmetic-wraps
  (testing "+ and inc in an instance: MAX - 1 plus 2 is MIN, no throw"
    (is (= 9223372036854775807 (add-k 9223372036854775806 1)))
    (is (= -9223372036854775808 (add-k 9223372036854775806 2)))
    (is (= -9223372036854775808 (inc-k 9223372036854775807 1)))
    (is (= java.lang.Long (class (add-k 9223372036854775806 2)))))
  (testing "* in an instance: 3037000499² fits; 3037000500² wraps to 3037000500² - 2^64"
    (is (= 9223372030926249001 (sq-k 3037000499 1)))
    (is (= -9223372036709301616 (sq-k 3037000500 1))))
  (testing "a long carry over any reads reaching 2^63 wraps to MIN"
    (is (= 9223372036854775807 (vsum [4611686018427387904 4611686018427387903])))
    (is (= -9223372036854775808 (vsum [4611686018427387904 4611686018427387904]))))
  (testing "the generic path answers the same"
    (is (= -9223372036854775808 (apply add-k [9223372036854775806 2])))
    (is (= -9223372036709301616 ((deref (var sq-k)) 3037000500 1)))))

(deftest unchecked-wraps
  (is (= -9223372036854775808 (uadd-k 9223372036854775807 1)))
  (is (= (add-k 9223372036854775807 1) (uadd-k 9223372036854775807 1))))

(deftest promotion-is-by-name
  (is (= 9223372036854775808N (addp-k 9223372036854775807 1))))

(deftest division-answers-by-value
  (is (= 3/2 (halve 3 2)))
  (is (ratio? (halve 3 2)))
  (is (= 2 (halve 4 2)))
  (is (= java.lang.Long (class (halve 4 2))))
  (testing "1/2 + 1 + 3/2 + 2: a Ratio, then 3N, then 5N"
    (is (= 5N (halves 5)))
    (is (not (ratio? (halves 5))))))

(deftest max-min-answer-the-winning-operand
  (is (= 2.0 (mx 1 2.0)))
  (is (= java.lang.Double (class (mx 1 2.0))))
  (is (= 7 (mx 7 2.0)))
  (is (= java.lang.Long (class (mx 7 2.0))))
  (is (= 1 (mn 1 2.0)))
  (is (= java.lang.Long (class (mn 1 2.0)))))

(deftest quot-and-category
  (is (= 3 (q 7 2)))
  (is (= -3 (q -7 2)))
  (is (= 3.0 (q 7.0 2)))
  (is (= java.lang.Double (class (q 7.0 2))))
  (is (thrown? ArithmeticException (q 1 0))))

(deftest an-integral-double-stays-a-double
  (is (= 3.0 (add-k 2.0 1)))
  (is (= java.lang.Double (class (add-k 2.0 1))))
  (is (= 3.5 (add-k 2.5 1))))

(deftest equality-keeps-categories
  (is (false? (same? 1 1.0)))
  (is (true? (num-eq? 1 1.0)))
  (is (true? (same? 3000000000 3000000000)))
  (is (false? (same? 3000000000 3000000001))))
