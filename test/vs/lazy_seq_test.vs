(ns lazy-seq-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L-LAZYSEQ — the delayed-sequence carrier in a LINKED PROGRAM.
;;
;; `(lazy-seq body)` expands to `(lazy-seq* (fn* [] body))` (macros.vs lazy-seq-core). core.vs builds the
;; carrier (`lazy-seq*`, a slab frame) and realizes it once (`vs--carrier-head`); the program's seq rows
;; route it (program-runtime.wat, the L-LAZYSEQ blocks). Without them nothing serves the name —
;; `(first (lazy-seq [1 2]))` would answer `RUN-TRIP form 0 user/lazy-seq*`.
;;
;; This suite pins the two properties the carrier exists for: a lazy seq READS like a seq, and it
;; stays LAZY — nothing runs until an item is read, each step runs once, and an infinite seq costs only
;; the steps actually read (every infinite seq below is read through a bounded op).

(defn lz-nats [n] (lazy-seq (cons n (lz-nats (inc n)))))
(def lz-calls (atom 0))
(defn lz-counted [n] (lazy-seq (swap! lz-calls inc) (cons n (lz-counted (inc n)))))

(deftest lazy-seq-reads-as-a-seq
  (testing "the seq rows over a finite body"
    (is (= 1 (first (lazy-seq [1 2]))))
    (is (= [2] (vec (rest (lazy-seq [1 2])))))
    (is (nil? (next (lazy-seq [1]))))
    (is (nil? (seq (lazy-seq nil))))
    (is (= 3 (count (lazy-seq [1 2 3]))))
    (is (= [1 2 3] (lazy-seq [1 2 3])))
    (is (empty? (lazy-seq [])))
    (is (seq? (lazy-seq [1])))
    (is (= "(1 2)" (pr-str (lazy-seq [1 2]))))))

(deftest lazy-seq-stays-lazy
  (testing "nothing runs at construction; each step runs once"
    (reset! lz-calls 0)
    (let [s (lz-counted 0)]
      (is (= 0 @lz-calls))
      (is (= [0 1 2] (vec (take 3 s))))
      (is (= 3 @lz-calls))
      (is (= 9 (nth s 9)))
      (is (= 10 @lz-calls))
      (is (= 0 (first s)))
      (is (= 10 @lz-calls))))
  (testing "an infinite seq costs only what is read"
    (is (= [0 1 2 3 4] (vec (take 5 (lz-nats 0)))))
    (is (= 1000 (nth (lz-nats 0) 1000)))
    (is (= [100 101] (vec (take 2 (drop 100 (lz-nats 0))))))
    (is (= [0 1 2] (vec (take-while (fn [x] (< x 3)) (lz-nats 0)))))
    (is (= 51 (some (fn [x] (when (> x 50) x)) (lz-nats 0))))
    (is (= [:a 0 1] (vec (take 3 (cons :a (lz-nats 0))))))))
