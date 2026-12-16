;; gaps: TS-U2.3
;; U2 step 3's rest, THE DOUBLE DOOR (docs/type-system/U2-unboxing.md step 3, "each carry takes its own typing"): an
;; accumulator the rung copy types a Double carries raw in the frame's f64 T1 local (jit_wasm.vs w5-emit-t1-door-d,
;; vs.wasm.backend d-t1-door-d). Each row names what the door must keep: a Long feed read as its long and converted, a
;; Double feed read as its f64, a feed of each kind in one loop, a subtraction (the accumulator first), the feed on either
;; side of +, and a feed that is neither (a Ratio), which leaves for the boxed copy with the row's own answer.
(ns u2-double-door-test
  (:require [clojure.test :refer [deftest is]]))

(defn sum-d [xs] (let [n (count xs)] (loop [i 0 acc 0.0] (if (< i n) (recur (inc i) (+ acc (nth xs i))) acc))))
(defn sum-d-left [xs] (let [n (count xs)] (loop [i 0 acc 0.0] (if (< i n) (recur (inc i) (+ (nth xs i) acc)) acc))))
(defn sub-d [xs] (let [n (count xs)] (loop [i 0 acc 100.0] (if (< i n) (recur (inc i) (- acc (nth xs i))) acc))))

(deftest long-feeds-convert
  (is (= 6.0 (sum-d [1 2 3])))
  (is (= 9.007199254740992E15 (sum-d [9007199254740992]))))

(deftest double-feeds-read-their-f64
  (is (= 0.75 (sum-d [0.25 0.5])))
  (is (= -0.0 (sum-d [-0.0]))))

(deftest mixed-feeds-in-one-loop
  (is (= 3.5 (sum-d [1 0.5 2])))
  (is (= 3.5 (sum-d-left [1 0.5 2]))))

(deftest subtraction-keeps-the-accumulator-first
  (is (= 94.5 (sub-d [5 0.5]))))

(deftest a-ratio-leaves-for-the-boxed-copy
  (is (= 1.5 (sum-d [1 1/2])))
  (is (= 2.5 (sum-d [1 1/2 1]))))
