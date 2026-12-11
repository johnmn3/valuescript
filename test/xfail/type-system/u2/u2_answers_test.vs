;; gaps: TS-U2.7
(ns u2-answers-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §2.2 (b)–(d); PLAN §9 item 4: \"keep Clojure's
   answers … never change a result to make a type simpler\"): through a typed entry and a guarded carry, Clojure's
   answers do not change.
   - Long + and * throw ArithmeticException on overflow (P3-immediates.md §5.1: type-stable, the overflow a throw), and
     unchecked-add wraps.
   - Integer / answers by value: a Long when it divides, else a Ratio, and Ratio sums answer a BigInt when whole.
   - max / min answer the winning operand in its own type.
   - quot follows the operands' category.
   - An integral Double stays a Double.
   - = keeps the categories apart where == does not.
   The callees are self-recursive by name, so the call is a call (u2_call_edge_test.vs's note).
   Red today: no typed entry exists, so these answers come from the boxed paths. The file pins that the typed paths give
   the same answers once they exist."
  (:require [clojure.test :refer [deftest is testing]]))

(defn add-k [x k] (if (<= k 0) x (add-k (+ x 1) (dec k))))
(defn sq-k [x k] (if (<= k 0) x (sq-k (* x x) (dec k))))
(defn uadd-k [x k] (if (<= k 0) x (uadd-k (unchecked-add x 1) (dec k))))
(defn halve [x y] (if (zero? y) 0 (/ x y)))
(defn halves [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (+ acc (halve i 2))) acc)))
(defn vsum [v] (loop [i 0 acc 0] (if (< i (count v)) (recur (inc i) (+ acc (nth v i))) acc)))
(defn mx [a b] (max a b))
(defn mn [a b] (min a b))
(defn q [a b] (quot a b))
(defn same? [a b] (= a b))
(defn num-eq? [a b] (== a b))

(deftest long-overflow-throws
  (testing "+ in an instance"
    (is (= 9223372036854775807 (add-k 9223372036854775806 1)))
    (is (thrown? ArithmeticException (add-k 9223372036854775806 2))))
  (testing "* in an instance: 3037000499² fits, 3037000500² does not"
    (is (= 9223372030926249001 (sq-k 3037000499 1)))
    (is (thrown? ArithmeticException (sq-k 3037000500 1))))
  (testing "a long carry past i32"
    (is (= 9223372036854775807 (vsum [4611686018427387904 4611686018427387903])))
    (is (thrown? ArithmeticException (vsum [4611686018427387904 4611686018427387904])))))

(deftest unchecked-wraps
  (is (= -9223372036854775808 (uadd-k 9223372036854775807 1))))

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
  (is (= java.lang.Double (class (q 7.0 2)))))

(deftest an-integral-double-stays-a-double
  (is (= 3.0 (add-k 2.0 1)))
  (is (= java.lang.Double (class (add-k 2.0 1))))
  (is (= 3.5 (add-k 2.5 1))))

(deftest equality-keeps-categories
  (is (false? (same? 1 1.0)))
  (is (true? (num-eq? 1 1.0)))
  (is (true? (same? 3000000000 3000000000)))
  (is (false? (same? 3000000000 3000000001))))
