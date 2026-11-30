(ns var-array-read-test
  "THE VAR ARRAY READ (jit_wasm.vs w5-emit-raw-read-var; vs.wasm.backend d-emit-raw-read-var): `(aget V i)` whose array is a
   var's value and whose index is a literal or an int local, read as a bit operand or an arithmetic operand. A raw short /
   int / float / double array answers its element with no box; any other value takes the call it took before. Every
   expected answer is JVM Clojure 1.12.0's."
  (:require [clojure.test :refer [deftest is testing]]))

(def ^:private ints (int-array [1 2 4 8 -16]))
(def ^:private shorts (short-array [3 5]))
(def ^:private doubles (double-array [0.5 2.25]))
(def ^:private boxed (object-array [7 9.5 nil]))
(def ^:private empty-ints (int-array 0))

(defn- bits-at [i] (bit-or (aget ints i) 0))
(defn- sum-ints [] (loop [i 0 s 0] (if (< i 5) (recur (inc i) (+ s (aget ints i))) s)))
(defn- sum-ints-plus [] (loop [t 0 s 0] (if (< t 5) (recur (+ t 1) (+ s (aget ints t))) s)))   ;; a counter (+ t 1) widens: an f64 index
(defn- mix-ints [] (loop [t 0 s 0] (if (< t 5) (recur (+ t 1) (bit-xor s (aget ints t))) s)))
(defn- xor-shorts [] (bit-xor (aget shorts 0) (aget shorts 1)))
(defn- add-doubles [] (+ (aget doubles 0) (aget doubles 1)))
(defn- scale [i] (* 2 (aget doubles i)))
(defn- boxed-plus [i] (+ 1 (aget boxed i)))
(defn- past-end [] (+ 1 (aget empty-ints 0)))

(deftest raw-arrays-held-by-vars
  (is (= 4 (bits-at 2)))
  (is (= -16 (bits-at 4)))
  (is (= -1 (sum-ints)))
  (is (= -1 (sum-ints-plus)))
  (is (= -1 (mix-ints)))
  (is (= 6 (xor-shorts)))
  (is (= 2.75 (add-doubles)))
  (is (= 4.5 (scale 1))))

(deftest every-other-value-takes-the-call
  (is (= 8 (boxed-plus 0)))
  (is (= 10.5 (boxed-plus 1)))
  (is (thrown? NullPointerException (boxed-plus 2)))
  (is (thrown? ArrayIndexOutOfBoundsException (past-end))))
