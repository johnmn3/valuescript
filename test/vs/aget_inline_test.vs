(ns aget-inline-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE ARRAY READ / WRITE INLINE (E15a, jit_wasm.vs / vs.wasm.backend d-emit-aget / d-emit-aset; VS_F3j): an `aget` / `aset`
;; whose array is a local reads / writes a builder's slot at the call site and sends everything else to the row by name. Every
;; answer here is the row's own (the shipped pair 3535c2e5, read through THE SESSION before the emitter change and after it,
;; identical): the inline path is a speed, never a meaning. Each array below is a fn's local or parameter, so each site is one
;; the inline takes; the index shapes cover both arms (a rung long — a loop counter, a literal, a bit op over them — and a boxed
;; value: a parameter, a Double, nil).

(defn- rd [a i] (aget a i))
(defn- wr [a i v] (aset a i v))

(deftest an-index-in-range-reads-and-writes-the-slot
  (let [a (make-array 4)]
    (dotimes [k 4] (aset a k (* k 10)))
    (is (= [0 10 20 30] [(aget a 0) (aget a 1) (aget a 2) (aget a 3)]))
    (is (= 60 (loop [i 0 s 0] (if (< i 4) (recur (inc i) (+ s (aget a i))) s))))
    (is (= 20 (rd a 2)))
    (is (= :x (wr a 1 :x)))
    (is (= :x (aget a 1)))
    (is (= 7 (aset a (bit-and 6 3) 7)))
    (is (= 7 (rd a 2))))
  (testing "a nil slot answers nil, as the row does"
    (let [a (make-array 3)]
      (is (nil? (rd a 1)))
      (wr a 2 nil)
      (is (nil? (aget a 2)))
      (is (= false (do (aset a 0 false) (aget a 0)))))))

(deftest an-index-out-of-range-throws-as-before
  (is (thrown? ArrayIndexOutOfBoundsException (rd (make-array 2) 2)))
  (is (= "Index 2 out of bounds for length 2" (try (rd (make-array 2) 2) (catch ArrayIndexOutOfBoundsException e (ex-message e)))))
  (is (= "Index -1 out of bounds for length 2" (try (rd (make-array 2) -1) (catch ArrayIndexOutOfBoundsException e (ex-message e)))))
  (is (= "Index 5 out of bounds for length 2" (try (wr (make-array 2) 5 1) (catch ArrayIndexOutOfBoundsException e (ex-message e)))))
  (is (thrown? ArrayIndexOutOfBoundsException (let [a (make-array 2)] (aget a 3)))))

(deftest a-typed-array-keeps-its-cast
  (let [a (int-array 3)]
    (aset a 1 7)
    (wr a 2 2.9)
    (is (= [0 7 2] [(aget a 0) (rd a 1) (aget a 2)])))
  (let [d (double-array 2)]
    (wr d 0 3)
    (is (= 3.0 (rd d 0)))))

(deftest a-map-nil-and-a-non-integer-index-are-the-row
  (is (= 1 (rd {:a 1} :a)))
  (is (nil? (rd {:a 1} :b)))
  (is (nil? (rd nil 0)))
  (let [a (make-array 2)]
    (wr a 1 3)
    (is (= 3 (rd a 1.7))))
  (is (= "aset: not an array: object" (try (wr {} 0 1) (catch IllegalArgumentException e (ex-message e))))))
