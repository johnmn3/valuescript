(ns bit-let-test
  "THE BIT LET (jit_wasm.vs w5-bit-let?; vs.wasm.backend d-emit-let-at / d-emit-tail-node): a let binding whose init is an
   `(aget a i)` the frame reads raw and whose every later read is an operand of a two-operand bit op is bound as the read's
   int, with no box. Any other read of the binding keeps it as it was. Every expected answer is JVM Clojure 1.12.0's."
  (:require [clojure.test :refer [deftest is testing]]))

(def ^:private table (int-array [3 5 -7 1024]))

(defn- sigma [w t]                            ;; SHA-256's schedule shape, small words: two read, shifted, mixed
  (let [x (aget w (- t 3)) y (aget w (- t 1))
        s0 (bit-xor (bit-or (unsigned-bit-shift-right x 1) (bit-shift-left x 7)) (unsigned-bit-shift-right x 2))
        s1 (bit-xor (bit-or (unsigned-bit-shift-right y 3) (bit-shift-left y 5)) (unsigned-bit-shift-right y 1))]
    (bit-or (bit-xor s0 s1) 0)))

(defn- from-var [i] (let [k (aget table i)] (bit-and k 255)))
(defn- in-tail [a n]                          ;; the binding in a loop body's tail let
  (loop [i 0 acc 0]
    (if (< i n)
      (let [v (aget a i)] (recur (inc i) (bit-xor acc (bit-shift-left v 1))))
      acc)))
(defn- also-returned [a] (let [v (aget a 0)] [(bit-and v 1) v]))   ;; v read as a value too: no bit let

(deftest bit-only-bindings
  (is (= 387 (sigma (int-array [1 2 3 4]) 4)))
  (is (= 387 (sigma (long-array [1 2 3 4]) 4)))
  (is (= 387 (sigma (object-array [1 2 3 4]) 4)))
  (is (= 1064884 (sigma (int-array [100 2000 3 40000]) 4)))
  (is (= 3 (from-var 0)))
  (is (= 249 (from-var 2)))
  (is (= 0 (from-var 3)))
  (is (= -2 (in-tail (int-array [3 5 -7 1024]) 3)))
  (is (= -2050 (in-tail (int-array [3 5 -7 1024]) 4)))
  (is (= -2050 (in-tail (object-array [3 5 -7 1024]) 4))))

(deftest a-value-read-keeps-the-binding
  (is (= [1 7] (also-returned (int-array [7]))))
  (is (= [0 6] (also-returned (object-array [6]))))
  (is (thrown? ArrayIndexOutOfBoundsException (sigma (int-array 2) 4))))
