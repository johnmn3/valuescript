;; vs-test-timeout: 300
(ns u7-new-rows-pins-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.8, the entry of 2026-12-18): the pins of the three rows of
   vs.cost.axioms that test/vs/u7_axiom_pins_test.vs does not hold — call/value (the applied patch's row, st18),
   call/multi and call/multi-box. WRITTEN 2026-12-18, NOT BUILT, NOT RUN: each row's count is read from the source its
   :why cites and has met no running kernel. A pin that measures more than its row is a wrong row: the row is
   corrected, never the pin.

   Each deftest is named as its row's :pin names it (u7_axiom_pins_test/<name>). They move into
   test/vs/u7_axiom_pins_test.vs, with their names in its `pinned`, once they have run and agree: until then that
   file's every-row-is-pinned-here does not hold (its table has rows whose pins are here).

   Each pin is the difference the raw rows' pins take (u7_axiom_pins_test more): n more trips of a loop of the call,
   from 1,000 trips to 2,000 and from 70,000 to 140,000 — past 65,535, where a number in a handle is a block a trip —
   allocate at most n times the row. What a call pays once (the method cache's fill, the scope's keep block) is in
   both windows and cancels."
  (:require [vs.cost.axioms :as axioms]
            [vs.cost.pin :as pin]
            [clojure.test :refer [deftest is]]))

(defn- more
  "what n more trips of the loop allocate: the measurement at 2n trips less the one at n, {:blocks :c15}
   (u7_axiom_pins_test more, copied: it is private there)"
  [f n]
  (let [n2 (nth [(* 2 n)] 0)
        a (pin/measure (fn [] (f n)))
        b (pin/measure (fn [] (f n2)))]
    {:blocks (- (:blocks b) (:blocks a)) :c15 (+ (:c15-grown a) (:c15-grown b))}))

(defn- loop-pin
  "n more trips of the loop allocate what n calls of the row may"
  [row f]
  (doseq [n [1000 70000]]
    (let [d (more f n)]
      (is (<= (:blocks d) (* n (:blocks row))) (str n " more trips: " (pr-str d)))
      (is (<= (:c15 d) (:c15 row)) (str n " trips: " (pr-str d))))))

;; ── call/value: THE PARAMETER CALL (st18) — a loop of (g x) for a parameter g, the board's hof-call. f1's own body
;; allocates nothing (its certificate: + of raw numbers), so what the loop allocates is the call through the value
(defn f1 [x] (+ x 3))
(defn apply-g [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) (< acc 0))))
(defn hof-loop [n] (apply-g f1 n))
(deftest call-value
  (let [row (axioms/row "call/value" [])]
    (is (some? row) "the row is in the table")
    (loop-pin row hof-loop)
    (is (= false (hof-loop 10)) "the loop runs: its sum is not negative")))

;; ── call/multi: THE MULTIMETHOD CALL — the board's multimethod-call, its two maps made before any window. Each method
;; answers a constant a handle holds unboxed, so what the loop allocates is the door's
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [_] 1)
(defmethod mm :b [_] 2)
(def ma {:kind :a})
(def mb {:kind :b})
(defn mm-loop [n] (let [a ma b mb] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) (< acc 0)))))
(deftest call-multi
  (let [row (axioms/row "call/multi" ["any" "any"])]
    (is (some? row) "the row is in the table")
    (loop-pin row mm-loop)
    (is (= 3 (+ (mm ma) (mm mb))) "each map reaches its method")))

;; ── call/multi-box: the same door where a method answers a number its module boxes as it returns — past 65,535
;; from the first trip, and a double
(defmulti mx (fn [x] (:kind x)))
(defmethod mx :a [x] (+ 100000 (count x)))
(defmethod mx :b [x] (+ 0.5 (count x)))
(defn mx-loop [n] (let [a ma b mb] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (< 0 (mx (if (even? i) a b))) (inc acc) acc)) (< acc 0)))))
(deftest call-multi-box
  (let [row (axioms/row "call/multi-box" ["any" "any"])]
    (is (some? row) "the row is in the table")
    (loop-pin row mx-loop)
    (is (= 100001 (mx ma)) "the long method's answer")
    (is (= 1.5 (mx mb)) "the double method's answer")))
