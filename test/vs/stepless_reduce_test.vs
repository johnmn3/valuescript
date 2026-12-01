;; stepless_reduce_test.vs — perf-C (2026-12-01): THE STEP-LESS REDUCE WITH A LITERAL REDUCING FN (analyzer.vs f1-stepless-site,
;; mode "reduce0"; macros.vs auto-walk-fold). `(reduce (fn [acc x] body…) init src)` with no stage is the loop its
;; one-stage twin already is: over a vector and over a Long range the fn's body runs in the loop, `reduced?` honoured;
;; any other source is core's own reduce, as written. Every expected value is Clojure's.
;; MEASURED before (pair d48f0cabdb9e5bf0, one thread, n = 5,000, bench/perfc/runs-2026-12-01/stepless-gate.txt):
;; (reduce (fn [acc i] (+ acc i)) 0 (range n)) 6,619 ns and 7.47 allocations an element; over a vector 1,561 ns and
;; 1.93; with one stage in front, (… (map inc (range n))), 12.9 ns and none.
(ns stepless-reduce-test
  (:require [clojure.test :refer [deftest is testing]]))

(def log (atom []))
(defn note! [x] (swap! log conj x) x)
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(def v (vec (range 10)))
(def big (vec (range 1000)))

(defn over-range [n] (reduce (fn [acc i] (+ acc i)) 0 (range n)))
(defn over-range-step [] (reduce (fn [acc i] (conj acc i)) [] (range 2 11 3)))
(defn over-range-down [] (reduce (fn [acc i] (conj acc i)) [] (range 5 0 -2)))
(defn over-range-empty [] (reduce (fn [acc i] (+ acc i)) 7 (range 0)))
(defn over-range-double [] (reduce (fn [acc x] (+ acc x)) 0 (range 0.5 3)))
(defn sum-of [xs] (reduce (fn [acc x] (+ acc x)) 0 xs))
(defn items-of [xs] (reduce (fn [acc x] (conj acc x)) [] xs))
(defn vals-of [m] (reduce (fn [acc [k v]] (+ acc v)) 0 m))
(defn stop-at [xs k] (reduce (fn [acc x] (if (= x k) (reduced acc) (+ acc x))) 0 xs))
(defn sharp [xs] (reduce #(+ %1 (* 2 %2)) 0 xs))
(defn captured [xs k] (reduce (fn [acc x] (+ acc (* k x))) 0 xs))
(defn nested [n] (reduce (fn [acc i] (+ acc (reduce (fn [a j] (+ a j)) 0 (range i)))) 0 (range n)))
(defn order [] (reduce (fn [acc x] (conj acc x)) (note! [:init]) (note! [1 2])))
(defn build-map [n] (reduce (fn [m i] (assoc m i (* i i))) {} (range n)))
(defn named-fn [xs] (reduce (fn step [acc x] (+ acc x)) 0 xs))
(defn max-of [xs] (reduce (fn [acc x] (if (nil? acc) x (max acc x))) nil xs))
(defn rev-str [s] (reduce (fn [acc c] (str c acc)) "" s))
(defn first-only [xs] (reduce (fn [acc x] (reduced x)) :none xs))
(defn count-calls [xs] (reduce (fn [acc x] (note! x) (inc acc)) 0 xs))

(deftest over-a-range
  (is (= 45 (over-range 10)))
  (is (= 0 (over-range 0)))
  (is (= [2 5 8] (over-range-step)))
  (is (= [5 3 1] (over-range-down)))
  (is (= 7 (over-range-empty)))
  (is (= 4.5 (over-range-double)))
  (is (= 10 (stop-at (range 10) 5)))
  (is (= 10 (nested 5)))
  (is (= {0 0 1 1 2 4} (build-map 3))))

(deftest over-a-vector
  (is (= 6 (sum-of [1 2 3])))
  (is (= 0 (sum-of [])))
  (is (= 9 (sum-of (subvec v 2 5))))
  (is (= 3 (stop-at [1 2 3 4] 3)))
  (is (= 12 (sharp [1 2 3])))
  (is (= 60 (captured [1 2 3] 10)))
  (is (= 3 (vals-of [[:a 1] [:b 2]])))
  (is (= 9 (max-of [3 9 2])))
  (is (nil? (max-of [])))
  (is (= 1 (first-only [1 2 3])))
  (is (= :none (first-only [])))
  (is (= [3 [7 8 9]] (do (reset! log []) (let [x (count-calls [7 8 9])] [x @log]))))
  (is (= 6 (named-fn [1 2 3]))))

(deftest any-other-source-is-cores-reduce
  (is (= 6 (sum-of '(1 2 3))))
  (is (= 6 (sum-of #{1 2 3})))
  (is (= 0 (sum-of nil)))
  (is (= 9 (sum-of (map inc [1 2 3]))))
  (is (= 3 (vals-of {:a 1 :b 2})))
  (is (= [[:a 1]] (items-of {:a 1})))
  (is (= [\a \b] (items-of "ab")))
  (is (= [1 2] (items-of (seq [1 2]))))
  (is (= "cba" (rev-str "abc")))
  (is (= 1 (stop-at '(1 2 3) 2))))

(deftest arguments-are-evaluated-once-in-order
  (is (= [[:init 1 2] [[:init] [1 2]]] (do (reset! log []) (let [x (order)] [x @log])))))

(defn sum-range [n] (reduce (fn [acc i] (+ acc i)) 0 (range n)))
(defn sum-vec [] (reduce (fn [acc x] (+ acc x)) 0 big))
(defn odd-vec [] (reduce (fn [acc x] (if (odd? x) (+ acc x) acc)) 0 big))

(deftest the-reducing-fn-is-not-called-by-value
  (let [n 1000
        [r1 a1] (allocs #(sum-range n))
        [r2 a2] (allocs #(sum-vec))
        [r3 a3] (allocs #(odd-vec))]
    (is (= [499500 499500 250000] [r1 r2 r3]))
    (is (< a1 100) (str "(reduce (fn [acc i] (+ acc i)) 0 (range 1000)): " a1 " allocations"))
    (is (< a2 100) (str "the same over a 1,000-long vector: " a2 " allocations"))
    (is (< a3 100) (str "a conditional reducing fn over a 1,000-long vector: " a3 " allocations"))))
