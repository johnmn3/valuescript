;; gaps: TS-U2.3
;; U2 step 3's rest, THE K-CARRY (docs/type-system/U2-unboxing.md §3.1 item 4, "w5-t1-plan admits k carries"): two
;; accumulators in one loop, each carried raw at its own type (jit_wasm.vs w5-t1-plan-env, w5-emit-t1-loop; vs.wasm.backend
;; d-emit-t1-loop). Each row names what the two carries must keep: two longs, a long and a Double, two Doubles, and a feed
;; that bails on either carry (a Ratio), whose bail boxes the other carry's new value, not its old one.
(ns u2-k-carry-test
  (:require [clojure.test :refer [deftest is]]))

(defn sum2 [xs ys]
  (let [n (count xs)]
    (loop [i 0 a 0 b 0] (if (< i n) (recur (inc i) (+ a (nth xs i)) (- b (nth ys i))) [a b]))))
(defn sum2-d [xs ys]
  (let [n (count xs)]
    (loop [i 0 a 0 b 0.0] (if (< i n) (recur (inc i) (+ a (nth xs i)) (+ b (nth ys i))) [a b]))))
(defn sum2-dd [xs ys]
  (let [n (count xs)]
    (loop [i 0 a 0.0 b 0.0] (if (< i n) (recur (inc i) (+ a (nth xs i)) (+ (nth ys i) b)) [a b]))))

(deftest two-long-carries
  (is (= [6 -60] (sum2 [1 2 3] [10 20 30]))))

(deftest a-long-and-a-double-carry
  (is (= [6 1.5] (sum2-d [1 2 3] [0.5 0.5 0.5]))))

(deftest two-double-carries
  (is (= [3.5 6.0] (sum2-dd [1 2.5] [2 4]))))

(deftest either-carry-bails-with-the-other-carrys-new-value
  (is (= [3/2 -3] (sum2 [1 1/2] [1 2])))
  (is (= [3 -3/2] (sum2 [1 2] [1 1/2])))
  (is (= [7/2 -30] (sum2 [1 1/2 2] [10 10 10]))))
