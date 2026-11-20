(ns wide-variadic-test
  "A fn takes up to twenty fixed params whatever its shape, as Clojure 1.12.0's (clojure.lang.IFn: invoke of 0-20 args,
   a RestFn's required arity any of them): a variadic fn of eight or more fixed params — a fn value, a single-arity
   defn, a multi-arity defn's rest arm, a multi-arity fn value's rest arm — called directly, through a value and
   through apply, with nothing, one and several args past its fixed ones; and the fixed arities to twenty beside them.

   MEASURED before (2026-11-20, pair 96a3910fdc, `vs run` and a compiled program alike): every fixed arity to twenty
   answered; a variadic fn VALUE of eight or more fixed params threw `Wrong number of args (n) passed to a fn` through
   apply; a single-arity rest defn of eight or more fixed params answered its rest unwrapped — `(dv8 0 … 7 99)` [7 99]
   for Clojure's [7 (99)] — and threw `nth: index out of bounds` with no rest arg. Every expectation is JVM Clojure
   1.12.0's answer to the same form."
  (:require [clojure.test :refer [deftest is testing]]))

(defn dv8 [p0 p1 p2 p3 p4 p5 p6 p7 & r] [p7 r])
(defn dv12 [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 & r] [p11 r])
(defn dv19 [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 & r] [p18 r])
(defn dm19 ([a] [:one a]) ([p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 & r] [:rest p18 r]))
(defn df20 [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 p19] [p0 p19])

(deftest a-variadic-defn-takes-its-fixed-params-and-a-rest
  (testing "8 fixed"
    (is (= [7 nil] (dv8 0 1 2 3 4 5 6 7)))
    (is (= [7 '(99)] (dv8 0 1 2 3 4 5 6 7 99)))
    (is (= [7 '(99 98)] (dv8 0 1 2 3 4 5 6 7 99 98)))
    (is (= [7 nil] (apply dv8 (range 8))))
    (is (= [7 '(8 9 10)] (apply dv8 (range 11))))
    (is (= [7 '(99)] (let [g dv8] (g 0 1 2 3 4 5 6 7 99))))
    (is (= [7 nil] (let [g dv8] (g 0 1 2 3 4 5 6 7)))))
  (testing "12 fixed"
    (is (= [11 nil] (dv12 0 1 2 3 4 5 6 7 8 9 10 11)))
    (is (= [11 '(99)] (dv12 0 1 2 3 4 5 6 7 8 9 10 11 99)))
    (is (= [11 '(99 98)] (dv12 0 1 2 3 4 5 6 7 8 9 10 11 99 98)))
    (is (= [11 nil] (apply dv12 (range 12))))
    (is (= [11 '(12 13 14)] (apply dv12 (range 15))))
    (is (= [11 '(99)] (let [g dv12] (g 0 1 2 3 4 5 6 7 8 9 10 11 99))))
    (is (= [11 nil] (let [g dv12] (g 0 1 2 3 4 5 6 7 8 9 10 11)))))
  (testing "19 fixed"
    (is (= [18 nil] (dv19 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18)))
    (is (= [18 '(99)] (dv19 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 99)))
    (is (= [18 '(99 98)] (dv19 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 99 98)))
    (is (= [18 nil] (apply dv19 (range 19))))
    (is (= [18 '(19 20 21)] (apply dv19 (range 22))))
    (is (= [18 '(99)] (let [g dv19] (g 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 99))))
    (is (= [18 nil] (let [g dv19] (g 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18))))))

(deftest a-variadic-fn-value-takes-its-fixed-params-and-a-rest
  (testing "8 fixed"
    (is (= [7 nil] (apply (fn [p0 p1 p2 p3 p4 p5 p6 p7 & r] [p7 r]) (range 8))))
    (is (= [7 '(8)] (apply (fn [p0 p1 p2 p3 p4 p5 p6 p7 & r] [p7 r]) (range 9))))
    (is (= [7 '(99 98)] (let [g (fn [p0 p1 p2 p3 p4 p5 p6 p7 & r] [p7 r])] (g 0 1 2 3 4 5 6 7 99 98))))
    (is (= [7 nil] (let [g (fn [p0 p1 p2 p3 p4 p5 p6 p7 & r] [p7 r])] (g 0 1 2 3 4 5 6 7)))))
  (testing "12 fixed"
    (is (= [11 nil] (apply (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 & r] [p11 r]) (range 12))))
    (is (= [11 '(12)] (apply (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 & r] [p11 r]) (range 13))))
    (is (= [11 '(99 98)] (let [g (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 & r] [p11 r])] (g 0 1 2 3 4 5 6 7 8 9 10 11 99 98))))
    (is (= [11 nil] (let [g (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 & r] [p11 r])] (g 0 1 2 3 4 5 6 7 8 9 10 11)))))
  (testing "19 fixed"
    (is (= [18 nil] (apply (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 & r] [p18 r]) (range 19))))
    (is (= [18 '(19)] (apply (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 & r] [p18 r]) (range 20))))
    (is (= [18 '(99 98)] (let [g (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 & r] [p18 r])] (g 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 99 98))))
    (is (= [18 nil] (let [g (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 & r] [p18 r])] (g 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18))))))

(deftest a-wide-rest-arm-beside-a-fixed-arm
  (is (= [:one 5] (dm19 5)))
  (is (= [:rest 18 nil] (dm19 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18)))
  (is (= [:rest 18 '(19 20)] (dm19 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20)))
  (is (= [:rest 18 '(19)] (apply dm19 (range 20))))
  (is (= [:rest 18 '(19)] (let [g dm19] (g 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19))))
  (is (= [:one 5] (let [g (fn ([a] [:one a]) ([p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 & r] [:rest p11 r]))] (g 5))))
  (is (= [:rest 11 '(12 13)] (apply (fn ([a] [:one a]) ([p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 & r] [:rest p11 r])) (range 14)))))

(deftest fixed-arities-to-twenty
  (is (= [0 19] (df20 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19)))
  (is (= [0 19] (apply df20 (range 20))))
  (is (= [0 19] (let [g df20] (g 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19))))
  (is (= [0 19] (apply (fn [p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 p19] [p0 p19]) (range 20)))))
