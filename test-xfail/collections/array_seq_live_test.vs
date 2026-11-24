(ns array-seq-live-test
    "A Java array's seq is a view of the array: a store made after `(seq a)` is read through the seq (clojure.lang.ArraySeq
   reads the array at each first). JVM Clojure 1.12.0 answers every row here (0 failures there, 2026-11-24).

   VS answers the array as it was when the seq was taken — MEASURED 2026-11-24 on the shipped pair CP18 (builder
   a1e26109) and on probe pair R1 alike, for an int, a double and an Object array: `int first 1 vec [1 2 3]`,
   `double rest first 2.0`, `object first 1`. So it is not the array's representation (R1's raw arrays and CP18's value
   slots agree, and an Object array was not touched). The producer: core.vs prog-h-seq-plain takes an array down the
   vector's chunked arm (prog-h-lzchunked?), whose rt-lix copies the items into a fresh builder; the kernel's own SEQ
   view of the array (rt-seq-from, which a raw array answers with a raw view) is the arm a Java array wants."
    (:require [clojure.test :refer [deftest is]]))

(deftest a-seq-reads-the-array-as-it-is
         (let [a (int-array [1 2 3])
               s (seq a)]
              (aset a 0 9)
              (is (= 9 (first s)))
              (is (= [9 2 3] (vec s))))
         (let [d (double-array [1.0 2.0])
               r (rest d)]
              (aset d 1 7.5)
              (is (= 7.5 (first r))))
         (let [o (object-array [1 2 3])
               s (seq o)]
              (aset o 0 9)
              (is (= 9 (first s)))))
