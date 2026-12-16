;; vs-test-timeout: 180
;; gaps: TS-UN.2
(ns un-doors-test
  "Unit N of docs/type-system/PLAN.md (docs/type-system/UN-one-number-system.md §2.2 \"Untyped operands\", §9 pair 2):
   the three doors and the long division. A door is where a typed loop meets an operand the compiler cannot class — a
   value out of a vector, a map, a call. It reads a Long or a Double out of its box in place and hands everything else
   to the tower's own row, so EVERY ANSWER IS THE ROW'S: each row below is asked in the loop shape (the door) and
   compared with the same operation through a function value (the row), and the JVM's answer is pinned beside it where
   it is a number (JVM Clojure 1.12, the reference of PLAN §3a).
   THE DOUBLE DOOR: a Double accumulator or operand meeting an unclassed operand (`(+ x (* 0.5 (nth v i)))`).
   T1'S DOOR: a long accumulator fed boxed Longs (`(+ acc (nth v i))`), now past the int range too.
   THE EQ DOOR: `=` / `not=` of a long and an unclassed operand.
   THE LONG DIVISION: `(/ a b)` of two longs — the exact quotient a Long, anything else a Ratio in lowest terms.
   This file runs twice, `bin/vs test <file>` and `bin/vs test --long-overflow throw <file>`; the one row the mode
   changes reads (vs.core/long-overflow-mode).
   The rows are pins of the tower's answers: a pair without the doors answers them through the rows. What they hold is
   that the doors change none — the edges a door reads in place are a Long past the int range, a Long past 2^53 (its
   exact value, not its double's), 3.0 and -0.0 (Doubles, never Longs), a BigInt, a Ratio, a BigDecimal, nil."
  (:require [clojure.test :refer [deftest is testing]]))

(defn id [x] x)
(defn nan? [x] (not (== x x)))
(defn mode [] (try (vs.core/long-overflow-mode) (catch Exception _ :wrap)))
(defn msg [f] (try (f) (catch ArithmeticException e (.getMessage e))))
(defn cls [f] (try (f) :no-throw (catch Exception e (.getName (class e)))))
(def MIN -9223372036854775808)
(def MAX 9223372036854775807)

;; ── THE DOUBLE DOOR ──────────────────────────────────────────────────────────────────
(defn dsum [v n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (* 0.5 (nth v i)))) x)))      ;; the operand second
(defn dfirst [v n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (* (nth v i) 0.5))) x)))    ;; the operand first
(defn dsub [v n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (- x (nth v i))) x)))              ;; straight into the fold
(defn ddiv [v n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (/ (nth v i) 2.0))) x)))      ;; a Double `/`, dividend
(defn dinv [v n] (loop [i 0 x 0.0] (if (< i n) (recur (inc i) (+ x (/ 1.0 (nth v i)))) x)))      ;; a Double `/`, divisor
(defn row-dsum [v] (reduce (fn [x e] ((id +) x ((id *) 0.5 e))) 0.0 v))                          ;; the rows, by fn value

(deftest double-door-numbers
  (testing "a Long: in the int range, past it, past 2^53 (its nearest double), the ends"
    (is (== 3 (dsum [1 2 3] 3)))
    (is (double? (dsum [1 2 3] 3)))
    (is (== 6442450944 (dsum [4294967296 8589934592] 2)))
    (is (== 4503599627370496 (dsum [9007199254740993] 1)))          ;; (double 9007199254740993) is ...992: ties to even
    (is (== 4611686018427387904 (dsum [MAX] 1)))
    (is (== -4611686018427387904 (dsum [MIN] 1)))
    (is (== 0 (dsum [0] 1))))
  (testing "a Double, in place"
    (is (== 2 (dsum [1.5 2.5] 2)))
    (is (== ##Inf (dsum [##Inf] 1)))
    (is (nan? (dsum [##NaN] 1)))
    (is (== 0 (dsum [-0.0] 1))))
  (testing "the other categories, by the tower's (double x)"
    (is (== 0.25 (dsum [1/2] 1)))
    (is (== 5 (dsum [10N] 1)))
    (is (== 0.75 (dsum [1.5M] 1)))
    (is (== 4.5 (dsum [2.5 1 7/2 2N] 4))))
  (testing "every shape answers the row"
    (doseq [v [[1 2 3] [4294967296 -8589934592] [9007199254740993 MAX MIN] [1.5 -0.0 3.0] [1/2 -7/3] [10N 1.5M]
               [2.5 1 7/2 2N 4294967296 1.5M]]]
      (is (= (row-dsum v) (dsum v (count v))) (str "dsum " (pr-str v)))
      (is (= (row-dsum v) (dfirst v (count v))) (str "dfirst " (pr-str v)))
      (is (= (reduce (fn [x e] ((id -) x e)) 0.0 v) (dsub v (count v))) (str "dsub " (pr-str v)))
      (is (= (reduce (fn [x e] ((id +) x ((id /) e 2.0))) 0.0 v) (ddiv v (count v))) (str "ddiv " (pr-str v)))
      (is (= (reduce (fn [x e] ((id +) x ((id /) 1.0 e))) 0.0 v) (dinv v (count v))) (str "dinv " (pr-str v))))))

(deftest double-door-division
  (is (== 2 (ddiv [1 3] 2)))
  (is (== 2147483653.25 (ddiv [1/2 10N 4294967296] 3)))
  (is (== 0.75 (dinv [2 4] 2)))
  (is (== ##Inf (dinv [0] 1)) "a Double over a long zero is the f64 division: Infinity, no throw (JVM: ##Inf)"))

(deftest double-door-refuses-what-the-row-refuses
  (doseq [x [nil "3" :k [3] \3 true]]
    (is (not= :no-throw (cls #(dsum [x] 1))) (str "dsum throws for " (pr-str x)))
    (is (= (cls #((id *) 0.5 x)) (cls #(dsum [x] 1))) (str "dsum's exception is the row's for " (pr-str x)))
    (is (= (cls #((id *) x 0.5)) (cls #(dfirst [x] 1))) (str "dfirst's exception is the row's for " (pr-str x)))
    (is (= (cls #((id /) x 2.0)) (cls #(ddiv [x] 1))) (str "ddiv's exception is the row's for " (pr-str x)))))

;; ── T1'S DOOR: a long accumulator fed out of a vector ───────────────────────────────
(defn lsum [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v i))) acc)))
(defn lsub [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (- acc (nth v i))) acc)))
(defn row-lsum [v] (reduce (fn [a e] ((id +) a e)) 0 v))

(deftest long-feed-in-place
  (testing "Longs past the int range stay exact"
    (is (= 8589934593 (lsum [4294967296 4294967297] 2)))
    (is (= 9007199254740994 (lsum [9007199254740993 1] 2)) "past 2^53: the long, not its double")
    (is (= 9007199254740993 (lsum [9007199254740992 1] 2)))
    (is (= -1 (lsum [MAX MIN] 2)))
    (is (= -8589934593 (lsub [4294967296 4294967297] 2)))
    (is (integer? (lsum [4294967296 4294967297] 2))))
  (testing "a feed that is no Long leaves the long loop for the tower's answer"
    (is (= 3.5 (lsum [1 2.5] 2)))
    (is (double? (lsum [3.0] 1)) "3.0 is a Double: (+ 0 3.0) is 3.0, never the Long 3")
    (is (double? (lsum [-0.0] 1)) "-0.0 is a Double")
    (is (= 3N (lsum [1 2N] 2)))
    (is (= (class ((id +) 1 2N)) (class (lsum [1 2N] 2))))
    (is (= 3/2 (lsum [1 1/2] 2)))
    (is (= 4294967298.5 (lsum [4294967296 2 0.5] 3))))
  (testing "every shape answers the row"
    (doseq [v [[1 2 3] [4294967296 4294967297 -1] [9007199254740993 9007199254740993] [MAX MIN 5] [1 2.5 4294967296]
               [3.0] [-0.0] [1 2N 3] [1 1/2 4294967296] [1.5M 2]]]
      (is (= (row-lsum v) (lsum v (count v))) (str "lsum " (pr-str v)))
      (is (= (class (row-lsum v)) (class (lsum v (count v)))) (str "lsum's class " (pr-str v)))))
  (testing "a non-number throws what the row throws"
    (doseq [x [nil "3" :k]]
      (is (= (cls #((id +) 0 x)) (cls #(lsum [x] 1))) (str "lsum " (pr-str x))))))

(deftest long-feed-overflow-by-mode
  ;; D1 (UN §2.1): the long + wraps by default and throws "long overflow" under --long-overflow throw
  (is (= (if (= :throw (mode)) "long overflow" MIN) (msg #(lsum [MAX 1] 2))))
  (is (= (if (= :throw (mode)) "long overflow" MAX) (msg #(lsub [MIN 1] 2)))))

;; ── THE EQ DOOR ──────────────────────────────────────────────────────────────────────
(defn eqn [v n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v i) k) (inc acc) acc)) acc)))
(defn eqn-rev [v n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k (nth v i)) (inc acc) acc)) acc)))
(defn nen [v n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (not= (nth v i) k) (inc acc) acc)) acc)))
(defn eq-zero [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v i) 0) (inc acc) acc)) acc)))
(defn eq-lit [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v i) 4294967807) (inc acc) acc)) acc)))
(defn eq-big [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v i) 9007199254740993) (inc acc) acc)) acc)))
(defn eq-min [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= -9223372036854775808 (nth v i)) (inc acc) acc)) acc)))

(def xs [0 1 3 -1 65535 65536 2147483647 2147483648 -2147483649 4294967807 9007199254740992 9007199254740993 MAX MIN
         0.0 -0.0 3.0 4294967807.0 9.007199254740992E15 ##NaN ##Inf 3N 4294967807N 6/2 7/2 3M nil :k "3" [3] \3 true])

(deftest eq-door-jvm-answers
  (is (= 3 (eqn [3 3.0 3N 6/2 3M "3" nil] 7 3)) "3, 3N and 6/2 are = 3; 3.0 and 3M are not (JVM)")
  (is (= 3 (eqn-rev [3 3.0 3N 6/2 3M "3" nil] 7 3)))
  (is (= 4 (nen [3 3.0 3N 6/2 3M "3" nil] 7 3)))
  (is (= 2 (eq-lit [4294967807 4294967807.0 4294967807N 4294967808] 4)) "a Long past the int range, and its BigInt")
  (is (= 1 (eq-big [9007199254740993 9007199254740992 9.007199254740992E15] 3)) "past 2^53: the exact long")
  (is (= 1 (eq-zero [0 0.0 -0.0 nil false] 5)))
  (is (= 1 (eq-min [MIN MAX -9.223372036854775808E18] 3))))

(deftest eq-door-answers-the-row
  (doseq [x xs]
    (doseq [k [0 3 -1 65536 2147483647]]
      (is (= (if ((id =) x k) 1 0) (eqn [x] 1 k)) (str "(= x k), x " (pr-str x) " k " k))
      (is (= (if ((id =) k x) 1 0) (eqn-rev [x] 1 k)) (str "(= k x), x " (pr-str x) " k " k))
      (is (= (if ((id not=) x k) 1 0) (nen [x] 1 k)) (str "(not= x k), x " (pr-str x) " k " k)))
    (is (= (if ((id =) x 0) 1 0) (eq-zero [x] 1)) (str "(= x 0), x " (pr-str x)))
    (is (= (if ((id =) x 4294967807) 1 0) (eq-lit [x] 1)) (str "(= x 4294967807), x " (pr-str x)))
    (is (= (if ((id =) x 9007199254740993) 1 0) (eq-big [x] 1)) (str "(= x 9007199254740993), x " (pr-str x)))
    (is (= (if ((id =) MIN x) 1 0) (eq-min [x] 1)) (str "(= MIN x), x " (pr-str x)))))

;; ── A DOOR'S OPERAND IS A BOX ─────────────────────────────────────────────────────────
;; A door takes an operand that is a boxed value (jit_wasm.vs w5-door-operand?). A raw scalar the walk typed itself — a
;; test's boolean, a count — is no door's operand and keeps the answer it had: a boolean is never `=` to a number
(defn raw-eq-let [x] (let [b (pos? x)] (if (= b 1) 1 2)))
(defn raw-eq-test [x] (if (= 0 (neg? x)) 1 2))
(defn raw-eq-loop [n] (loop [i 0 k 0] (if (< i n) (recur (inc i) (let [b (even? i)] (if (= b 1) (inc k) k))) k)))
(defn raw-ne [x] (if (not= (zero? x) 0) 1 2))
(defn raw-dfold [x] (+ 0.5 (if (pos? x) 1 2)))
(defn raw-ddiv [v] (/ (count v) 2.0))
(defn raw-dloop [s] (loop [i 0 x 0.0] (if (< i 3) (recur (inc i) (+ x (count s))) x)))

(deftest a-doors-operand-is-a-box
  (is (= [2 2] [(raw-eq-let 3) (raw-eq-let -3)]) "(= true 1) and (= false 1) are false")
  (is (= [2 2] [(raw-eq-test 3) (raw-eq-test -3)]) "(= 0 false) and (= 0 true) are false")
  (is (= 0 (raw-eq-loop 6)) "no boolean is 1")
  (is (= [1 1] [(raw-ne 0) (raw-ne 5)]) "(not= true 0) and (not= false 0) are true")
  (is (= [1.5 2.5] [(raw-dfold 3) (raw-dfold -3)]))
  (is (= [1.5 0.0] [(raw-ddiv [1 2 3]) (raw-ddiv [])]))
  (is (= [6.0 3.0] [(raw-dloop "ab") (raw-dloop [1])])))

;; ── THE LONG DIVISION ────────────────────────────────────────────────────────────────
(defn dr [n] (loop [i 1 acc 0] (if (< i n) (recur (inc i) (if (integer? (/ i 3)) (inc acc) acc)) acc)))

(deftest long-division
  (testing "an exact quotient is the Long"
    (is (= 2 (/ (id 6) 3)))
    (is (integer? (/ (id 6) 3)))
    (is (= -2 (/ (id 6) -3)))
    (is (= 0 (/ (id 0) 5)))
    (is (= -7 (/ (id 7) -1)))
    (is (= -4611686018427387904 (/ (id MIN) 2)))
    (is (= MAX (/ (id MAX) 1)))
    (is (= 9223372036854775808N (/ (id MIN) -1)) "the one quotient past a long: a BigInt (JVM)"))
  (testing "anything else is the Ratio in lowest terms, the sign on the numerator"
    (is (ratio? (/ (id 7) 3)))
    (is (= 7/3 (/ (id 7) 3)))
    (is (= "7/3" (str (/ (id 7) 3))))
    (is (= "-7/3" (str (/ (id -7) 3))))
    (is (= "-7/3" (str (/ (id 7) -3))))
    (is (= "7/3" (str (/ (id -7) -3))))
    (is (= "3/2" (str (/ (id 6) 4))))
    (is (= 3 (numerator (/ (id 6) 4))))
    (is (= 2 (denominator (/ (id 6) 4))))
    (is (= "9223372036854775807/2" (str (/ (id MAX) 2))))
    (is (= "-9223372036854775808/3" (str (/ (id MIN) 3))))
    (is (= "-1/9223372036854775807" (str (/ (id -1) MAX))))
    (is (= "1/9223372036854775808" (str (/ (id -1) MIN)))))
  (testing "a division's Ratio is the literal's value"
    (is (= 1/3 (/ (id 1) 3)))
    (is (= (hash 1/3) (hash (/ (id 1) 3))))
    (is (contains? #{1/3} (/ (id 2) 6)))
    (is (= 1 (get {1/3 1} (/ (id 3) 9))))
    (is (= 1 (+ (/ (id 1) 3) (/ (id 2) 3))))
    (is (= 7 (* 3 (/ (id 7) 3))))
    (is (< (/ (id 1) 3) (/ (id 1) 2)))
    (is (= 0.5 (double (/ (id 1) 2)))))
  (testing "zero"
    (is (= "Divide by zero" (msg #(/ (id 7) (id 0))))))
  (testing "the loop shape (the scoreboard's div-ratio row)"
    (is (= 3 (dr 10)))
    (is (= 333 (dr 1000)))))
