(ns nary-arith-rows-test
  "The fold names' exact 3- and 4-operand rows (core.vs prog--vs-core--num-<op>--3 / --4; the aegis integration bake,
   docs/vs-crypto-libs/AEGIS-BAKE-REPORT.md §4.3). A user namespace's + - * / +' -' *' max min route to vs.core/num-*
   (UP1 A2); before these rows a call with three or four operands took the name's spread row — every argument packed
   into a rest vector, then folded. MEASURED on the bake's landing (builder be9c3358): (+ a b c) 5,872 B a call,
   (+ a b c d) 8,441 B, (* a b c) and (- a b c) 5,924 B, every byte kept by a slab with no collector. The rows fold
   through the 2-arg row as the spread row does: the same values, the same exceptions, every argument evaluated first."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- pages [] (vs.core/rt-memory-pages))
(defn- grown-pages [n f] (let [p0 (pages)] (loop [i 0] (when (< i n) (f i) (recur (inc i)))) (- (pages) p0)))
(defn- throws? [f] (try (f) false (catch :default _e true)))

(deftest three-and-four-operands-fold-as-clojure
  (testing "the values"
    (is (= 6 (+ 1 2 3)))
    (is (= 10 (+ 1 2 3 4)))
    (is (= 7 (- 10 1 2)))
    (is (= 4 (- 10 1 2 3)))
    (is (= 24 (* 2 3 4)))
    (is (= 24 (* 1 2 3 4)))
    (is (= 2 (/ 12 2 3)))
    (is (= 1/6 (/ 1 2 3)))
    (is (= 1/24 (/ 1 2 3 4)))
    (is (= 6 (+' 1 2 3)))
    (is (= 7 (-' 10 1 2)))
    (is (= 24 (*' 2 3 4)))
    (is (= 5 (max 1 5 3)))
    (is (= 9 (max 1 5 3 9)))
    (is (= 2 (min 4 2 9)))
    (is (= 1 (min 4 2 9 1))))
  (testing "the classes"
    (is (= 6.5 (+ 1.5 2 3)))
    (is (float? (+ 1.5 2 3)))
    (is (integer? (+ 1 2 3 4)))
    (is (= 7/2 (+ 1/2 1 2))))
  (testing "the exceptions, where the left fold raises them"
    (let [m 9223372036854775807]
      ;; docs/semantics.md D1 (the 2026-12-11 ruling): + on longs wraps, and the wrapped sum comes back to m; only a
      ;; program compiled with --long-overflow throw stops at the fold's first step, as Clojure does
      (is (= (if (= :throw (vs.core/long-overflow-mode)) :threw m) (try (+ m 1 -1) (catch ArithmeticException _e :threw))))
      (is (= m (+' m 1 -1)))
      (is (throws? #(+ 1 2 "a")))
      (is (throws? #(/ 1 0 2)))))
  (testing "every argument is evaluated, left to right, before the fold"
    (let [log (atom [])
          f (fn [x] (swap! log conj x) x)]
      (is (= 10 (+ (f 1) (f 2) (f 3) (f 4))))
      (is (= [1 2 3 4] @log)))))

(deftest three-and-four-operands-pack-no-rest-vector
  (testing "20,000 calls grow the slab under 80 pages — 256 B a call; a no-op closure call costs ~63 B here, and
            the spread row 5,872 B (1,792 pages)"
    (is (< (grown-pages 20000 (fn [i] (+ i 2 3))) 80))
    (is (< (grown-pages 20000 (fn [i] (+ i 2 3 4))) 80))
    (is (< (grown-pages 20000 (fn [i] (* i 2 3))) 80))
    (is (< (grown-pages 20000 (fn [i] (- i 2 3))) 80))))

(deftest the-bit-fold-names-take-the-same-rows
         (testing
           "values: each the left fold of its 2-arg row (Clojure's variadic bit ops reduce)"
           (is (= 7 (bit-or 1 2 4)))
           (is (= 15 (bit-or 1 2 4 8)))
           (is (= 1 (bit-and 7 3 5)))
           (is (= 0 (bit-and 7 3 5 8)))
           (is (= 6 (bit-xor 1 2 5)))
           (is (= 14 (bit-xor 1 2 5 8)))
           (is (= 8 (bit-and-not 15 3 4)))
           (is (= 0 (bit-and-not 15 3 4 8))))
         (testing
           "a non-integer operand is refused, as by the spread row"
           (is (throws? #(bit-or 1 2 1.5))))
         (testing
           "20,000 calls grow the slab under 80 pages (MEASURED before: (bit-or a b c) 5,872 B a call, 4 operands 8,441)"
           (is (< (grown-pages 20000 (fn [i] (bit-or i 2 4))) 80))
           (is (< (grown-pages 20000 (fn [i] (bit-or i 2 4 8))) 80))
           (is (< (grown-pages 20000 (fn [i] (bit-and i 7 3))) 80))
           (is (< (grown-pages 20000 (fn [i] (bit-xor i 7 3))) 80))))
