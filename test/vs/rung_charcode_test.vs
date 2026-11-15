;; rung_charcode_test.vs — L24 R6 (L2): (.charCodeAt s i) as a rung long (jit_wasm.vs w5-emit-rung-charcode, vs.wasm.backend
;; d-rung-charcode). The answer is this platform's on every path: the UTF-8 byte of s at byte index i, a Long, -1 past either end. The
;; calls run inside a defn's loop — the rung path — with the index a proven long, a boxed value from a map, and out of range; the target
;; a literal, a built string and a multi-byte one. The expectations are the committed builder's answers.
(ns rung-charcode-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn count-q [s] (let [n (count s)] (loop [i 0 k 0] (if (< i n) (recur (inc i) (if (= (.charCodeAt s i) 34) (inc k) k)) k))))
(defn sum-codes [s n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.charCodeAt s i))) acc)))
(defn code-boxed [s m] (loop [j 0 r 0] (if (< j 1) (recur (inc j) (+ 0 (.charCodeAt s (get m :i)))) r)))
(defn codes-from [s i] (loop [j 0 r []] (if (< j 3) (recur (inc j) (conj r (.charCodeAt s (+ i j)))) r)))

(deftest char-code-in-loops
  (testing "a proven-long index"
    (is (= 0 (count-q "abc")))
    (is (= 100 (count-q (apply str (repeat 100 "a\"")))) "a built string")
    (is (= (+ 97 98 99) (sum-codes "abc" 3)))
    (is (= [98 99 -1] (codes-from "abc" 1)) "past the end is -1")
    (is (= [-1 97 98] (codes-from "abc" -1)) "before the start is -1"))
  (testing "a boxed index"
    (is (= 98 (code-boxed "abc" {:i 1})))
    (is (= -1 (code-boxed "abc" {:i 5}))))
  (testing "multi-byte text answers its UTF-8 bytes"
    (is (= [195 169 -1] (codes-from "é" 0)))
    (is (= [97 226 130] (codes-from "a€b" 0)))))
