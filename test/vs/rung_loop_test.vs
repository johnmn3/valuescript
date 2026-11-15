;; rung_loop_test.vs — L24 R6 (L3): a loop whose every exit is a long is a rung value (jit_wasm.vs w5-loop-rung-mt /
;; w5-emit-loop-at, vs.wasm.backend d-emit-loop-at). A recur and a `throw` are no exits. The loops sit where a long is
;; consumed — a recur feed of an outer loop, a let init, an operand — and their answers are the boxed path's.
(ns rung-loop-test
  (:require [clojure.test :refer [deftest is testing]]))

;; the scanner's shape: the outer counter fed by an inner loop that exits with (inc i) or throws
(defn skip-strings [s]
  (let [n (count s)]
    (loop [j 0 k 0]
      (if (>= j n)
        k
        (let [c (.charCodeAt s j)]
          (if (= c 34)
            (recur (loop [i (inc j)]
                     (let [d (.charCodeAt s i)]
                       (cond (< d 0) (throw (ex-info "unterminated" {:at i}))
                             (= d 34) (inc i)
                             (= d 92) (recur (+ i 2))
                             :else (recur (inc i)))))
                   (inc k))
            (recur (inc j) k)))))))

(defn sum-to [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (loop [k 0 a 0] (if (< k i) (recur (inc k) (+ a 1)) a)))) acc)))
(defn first-at-least [v m] (let [x (loop [i 0] (if (>= (* i i) m) i (recur (inc i))))] (+ x v)))
(defn mixed [n] (loop [i 0] (if (< i n) (recur (inc i)) (if (= i 3) :three i))))
;; L3b: small loop helpers the inliner copies into their caller's loop (a template may hold a loop, a throw, and a recur
;; inside its own loop) — and one whose recur targets the fn itself, which it must not copy
(defn- str-end [s i]
  (loop [i (inc i)]
    (let [d (.charCodeAt s i)]
      (cond (< d 0) (throw (ex-info "unterminated" {:at i})) (= d 34) (inc i) (= d 92) (recur (+ i 2)) :else (recur (inc i))))))
(defn- count-down [n acc] (if (<= n 0) acc (recur (dec n) (inc acc))))
(defn skip-strings-called [s]
  (let [n (count s)]
    (loop [j 0 k 0]
      (if (>= j n) k (if (= (.charCodeAt s j) 34) (recur (str-end s j) (inc k)) (recur (inc j) k))))))
(defn count-downs [m] (loop [i 0 acc 0] (if (< i m) (recur (inc i) (+ acc (count-down i 0))) acc)))

(deftest loops-as-longs
  (testing "an inner loop as a recur feed, its throw no exit"
    (is (= 2 (skip-strings "a\"bc\"d\"e\\\"f\"g")))
    (is (= 0 (skip-strings "abc")))
    (is (thrown? Exception (skip-strings "a\"bc"))))
  (testing "nested loop values, a let init"
    (is (= 45 (sum-to 10)))
    (is (= 0 (sum-to 0)))
    (is (= 17 (first-at-least 10 49))))
  (testing "a loop of mixed exits stays boxed"
    (is (= :three (mixed 3)))
    (is (= 5 (mixed 5))))
  (testing "loop helpers called from a loop: inlined, a fn-level recur not"
    (is (= 2 (skip-strings-called "a\"bc\"d\"e\\\"f\"g")))
    (is (thrown? Exception (skip-strings-called "a\"bc")))
    (is (= 45 (count-downs 10)))))
