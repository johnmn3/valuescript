(ns collate-compiler-wat-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; The collation of UP1's compiler work (B4 D2 D3 D4 D5: case/condp, user defmacro, syntax-quote, compiler traps, reader
;; literals) and its WAT work (B1 B2 C4: arity raises, catchable sites, the regex engine) over main, which carries the
;; A5 + A2 + source-map collation. Both lanes were written on 5afa68c, before A5 and A2. Each deftest pins one
;; interaction the merges carried or the collation fixed. Operands go through `id` so no compile-time fold sees a
;; constant.

(defn- id [x] x)

(defn- thrown
  "the class name of what f throws, or :no-throw"
  [f]
  (try (f) :no-throw (catch Throwable e (.getName (class e)))))

(defn- cname [x] (.getName (class x)))

;; D2 × A2: the macro evaluator computes in the compiler's numbers; under A2 its integers read back as Longs, an
;; inexact quotient as a Ratio, a Double operand's result as a Double (the collation's evaluator fix)
(defmacro cw-mul [] (* 5 5))
(defmacro cw-plus [] (+ 20 5))
(defmacro cw-inc [] (inc 24))
(defmacro cw-quot [] (quot 7 2))
(defmacro cw-div [] (/ 6 3))
(defmacro cw-ratio [] (/ 1 2))
(defmacro cw-neg-ratio [] (/ 2 -4))
(defmacro cw-dbl [] (* 5 2.0))
(defmacro cw-chain [] (* 2 (+ 1 2)))
(defmacro cw-range [] (vec (range 3)))
(defmacro cw-freq [] (frequencies [:a :a :b]))
(defmacro cw-idx [] (vec (map-indexed (fn [i x] i) [:x :y])))
(defmacro cw-cmp [] (compare 1 2))

(deftest macro-arithmetic-is-clojures
  (testing "integers computed at expansion are Longs"
    (is (= 25 (cw-mul)))
    (is (= "java.lang.Long" (cname (cw-mul))))
    (is (= 25 (cw-plus)))
    (is (= "java.lang.Long" (cname (cw-plus))))
    (is (= "java.lang.Long" (cname (cw-inc))))
    (is (= 3 (cw-quot)))
    (is (= 6 (cw-chain)))
    (is (= -1 (cw-cmp)))
    (is (= "java.lang.Long" (cname (cw-cmp)))))
  (testing "a quotient is a Long when exact, else the Ratio"
    (is (= 2 (cw-div)))
    (is (= "java.lang.Long" (cname (cw-div))))
    (is (= 1/2 (cw-ratio)))
    (is (ratio? (cw-ratio)))
    (is (= -1/2 (cw-neg-ratio))))
  (testing "a Double operand gives the Double"
    (is (= 10.0 (cw-dbl)))
    (is (= "java.lang.Double" (cname (cw-dbl)))))
  (testing "counts and indices are Longs"
    (is (= [0 1 2] (cw-range)))
    (is (every? #(= "java.lang.Long" (cname %)) (cw-range)))
    (is (= {:a 2 :b 1} (cw-freq)))
    (is (= [0 1] (cw-idx)))))

;; D3 × A2: a syntax-quoted `+` is clojure.core/+, which a user namespace routes to the tower as it routes a bare `+`
(defmacro cw-add [a b] `(+ ~a ~b))

(deftest syntax-quoted-arithmetic-is-the-towers
  (is (= 5/6 (cw-add 1/2 1/3)))
  (is (= 3 (cw-add (id 1) (id 2))))
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): the routed + wraps, and throws
  ;; only under --long-overflow throw — the syntax-quoted + follows the mode exactly as a bare + does. Before:
  ;; ArithmeticException in every program
  (is (= (if (= :throw (vs.core/long-overflow-mode)) "java.lang.ArithmeticException" :no-throw)
         (thrown #(cw-add (id 9223372036854775807) 1))))
  (is (= (try (+ (id 9223372036854775807) 1) (catch ArithmeticException _ :threw))
         (try (cw-add (id 9223372036854775807) 1) (catch ArithmeticException _ :threw)))))

;; A5 × D3 (vs-quote): the quoted datum keeps its reader metadata, and a backtick inside it is its expansion
(deftest a-quoted-datum-keeps-its-meta-and-its-backtick-expands
  (let [x '^{:a 1} [`y]]
    (is (= {:a 1} (meta x)))
    (is (= '[(quote collate-compiler-wat-test/y)] x))))

;; B2 × A2: (first <number>) refuses every number class A2 adds, as seq refuses it
(deftest first-of-an-exact-number-raises
  (is (= "java.lang.IllegalArgumentException" (thrown #(first (id 1/2)))))
  (is (= "java.lang.IllegalArgumentException" (thrown #(first (id 1.5M)))))
  (is (= "java.lang.IllegalArgumentException" (thrown #(first (id 2N))))))

;; A5 × B1 ($papply): apply derefs a var first, then spreads past three arguments through $calln
(defn add3 [a b c] (+ a b c))
(deftest apply-derefs-a-var-and-spreads-every-tail
  (is (= 6 (apply #'add3 (id [1 2 3]))))
  (is (= 15 (apply + 1 2 3 4 (id [5]))))
  (is (= 21 (apply + 1 2 (id [3 4 5 6])))))

;; C4 × A2: the regex rows over A2's numbers — a count past 4,096 (a Long box) and a boxed split limit
(deftest regex-rows-over-the-tower
  (is (= 5000 (count (re-seq #"a" (apply str (repeat (id 5000) "a"))))))
  (is (= ["a" "b" "c"] (str/split (id "a,b,c") #"," (id 5000))))
  (is (= "123" (re-find #"\d+" (id "abc123")))))

;; core.vs union: re-pattern compiles at once (C4), a bigint literal rides A2's exact literal
(deftest re-pattern-and-bigint-literals
  (is (= "a+" (str (re-pattern (id "a+")))))
  (is (= "java.util.regex.PatternSyntaxException" (thrown #(re-pattern (id "(")))))
  (is (= "18446744073709551616" (str 18446744073709551616N)))
  (is (= "clojure.lang.BigInt" (cname 18446744073709551616N))))
