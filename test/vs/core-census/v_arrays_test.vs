;; gaps: CC-MISC-05 CC-MISC-06 CC-MISC-07 CC-MISC-08 · constraints: C14
;;
;; C14: the v/*-array constructors store VSv1's element widths. VSv1 (1b37d45e:src/vs/runtime.js:5442-5445):
;;   'v/int-array'    (x) => V.eveIntArray(+(x))       -- int32 elements (core.js:4480 `_eveArray(s(), 'int32', n)`)
;;   'v/long-array'   (x) => V.eveIntArray(+(x))       -- ALSO int32 elements (VSv1 maps long to eveIntArray)
;;   'v/float-array'  (x) => V.eveFloatArray(+(x))     -- float32 elements (core.js:4481)
;;   'v/double-array' (x) => V.eveDoubleArray(+(x))    -- float64 elements (core.js:4482)
;; An element store goes through a typed view (`meta.i32[...] = val`, core.js:4466), so an int32 element keeps the low
;; 32 bits of the value as a signed int and a float32 element rounds to the nearest 32-bit float. The observable is the
;; value a stored element reads back as: 0.1 in a float element reads 0.10000000149011612; 4294967301 (2^32 + 5) in an
;; int or long element reads 5 and 2147483648 reads -2147483648. The sub-plan's C14 text says 8 bytes for long; VSv1's
;; row (cited) stores 4 and the test pins VSv1 (master plan section 2 rule 5).
;;
;; RED on the committed builder: vs.core/vs-v-float-array is (prog--float-array--1 n), whose element store keeps the
;; double (0.1 reads 0.1), and the int/long elements keep the whole value.
(ns v-arrays-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest v-array-lengths
  (is (= 3 (alength (v/int-array 3))))
  (is (= 3 (alength (v/long-array 3))))
  (is (= 3 (alength (v/float-array 3))))
  (is (= 3 (alength (v/double-array 3))))
  (is (= [0 0 0] (vec (map int (v/int-array 3))))))

(deftest v-float-array-stores-f32
  (let [a (v/float-array 1)]
    (aset a 0 0.1)
    (is (= 0.10000000149011612 (double (aget a 0))) "a 32-bit float element")))

(deftest v-double-array-stores-f64
  (let [a (v/double-array 1)]
    (aset a 0 0.1)
    (is (= 0.1 (aget a 0)) "a 64-bit float element")))

(deftest v-int-array-stores-i32
  (let [a (v/int-array 2)]
    (aset a 0 4294967301)
    (aset a 1 2147483648)
    (is (= 5 (aget a 0)) "the low 32 bits")
    (is (= -2147483648 (aget a 1)) "as a signed int")))

(deftest v-long-array-stores-i32
  (let [a (v/long-array 2)]
    (aset a 0 4294967301)
    (aset a 1 2147483648)
    (is (= 5 (aget a 0)) "VSv1's v/long-array is eveIntArray: int32 elements")
    (is (= -2147483648 (aget a 1)))))
