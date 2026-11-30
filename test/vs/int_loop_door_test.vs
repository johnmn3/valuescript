(ns int-loop-door-test
  "THE INT LOOP DOOR (jit_wasm.vs, w5-emit-loop-at; vs.wasm.backend d-emit-loop-at): a loop binding whose init is
   `(aget L k)` — L an array local, k a literal — and whose every recur feeds it an int runs unboxed when L is, at run
   time, a raw short / int array that k indexes; any other L runs the loop as it was. Each row below runs the same loop
   over both kinds of L, and over an L whose elements no int binding could hold, so the copy the guard picks must answer
   what the other would. Every expected answer is JVM Clojure 1.12.0's."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- swap-xor [arr n]                       ;; two candidates, each fed by the other or by a bit op
  (loop [i 0 a (aget arr 0) b (aget arr 1)]
    (if (< i n) (recur (inc i) (bit-xor a b) a) [a b])))

(defn- or-one [arr n]                         ;; one candidate beside an ordinary counter
  (loop [i 0 a (aget arr 0)]
    (if (< i n) (recur (inc i) (bit-or a 1)) a)))

(defn- rounds [arr n]                         ;; SHA-256's shape: words passed down a chain, two fresh each round
  (loop [t 0 a (aget arr 0) b (aget arr 1) c (aget arr 2) d (aget arr 3)]
    (if (< t n)
      (let [t1 (bit-or (+ d (bit-xor a b)) 0)]
        (recur (+ t 1) (bit-or (+ t1 c) 0) a b (bit-or (+ c t1) 0)))
      (do (aset arr 0 (bit-or (+ (aget arr 0) a) 0)) (aset arr 3 (bit-or (+ (aget arr 3) d) 0)) [a b c d]))))

(deftest raw-int-arrays-take-the-typed-copy
  (is (= [6 3] (swap-xor (int-array [3 5]) 4)))
  (is (= [6 3] (swap-xor (short-array [3 5]) 4)))
  (is (= 7 (or-one (int-array [6]) 3)))
  (is (= [1820 881 430 1820] (rounds (int-array [1 2 3 4]) 8))))

(deftest every-other-array-runs-the-loop-as-it-was
  (testing "the same numbers, held boxed"
    (is (= [6 3] (swap-xor (object-array [3 5]) 4)))
    (is (= [6 3] (swap-xor (long-array [3 5]) 4)))
    (is (= 7 (or-one (long-array [6]) 3)))
    (is (= [1820 881 430 1820] (rounds (object-array [1 2 3 4]) 8))))
  (testing "values no int binding holds: the loop runs no round, the inits come back as they were"
    (is (= [:k "j"] (swap-xor (object-array [:k "j"]) 0)))
    (is (nil? (or-one (object-array [nil]) 0)))
    (is (= 2.5 (or-one (double-array [2.5]) 0)))))

(deftest an-index-past-the-end-throws-as-before
  (is (thrown? ArrayIndexOutOfBoundsException (swap-xor (int-array 1) 2)))
  (is (thrown? ArrayIndexOutOfBoundsException (or-one (int-array 0) 1))))
