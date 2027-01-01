;; binary_join_linear_test.vs — `binary` of a byte array, of a sequence of byte values and of many pieces copies each byte a
;; fixed number of times (core.vs prog-h-arr-bytes-str, prog--binary--&). Before, each step copied the bytes so far:
;; 8,000 bytes one at a time make 8,000 strings of 4,000 bytes on average, 32 MB. The bound here is 1,000 bytes allocated
;; for each byte joined, 8 MB; the bytes counted are the kernel's own (vs.memstat lap!), not a time.
(ns binary-join-linear-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as ms]))

(defn signed [i] (- (mod (* 7 i) 256) 128))
(defn array-of [n] (byte-array (map signed (range n))))
(defn ubytes [b] (mapv (fn [i] (binary-ubyte b i)) (range (count b))))
(defn expected [n] (mapv (fn [i] (bit-and (signed i) 255)) (range n)))

(deftest an-array-is-its-bytes
  ;; round each edge: empty, one, an index past 4,095, a leaf past 10,216 bytes
  (doseq [n [0 1 2 255 256 4095 4096 4097 10215 10216 10217 20000]]
    (let [b (binary (array-of n))]
      (is (binary? b))
      (is (= n (count b)))
      (is (= (expected n) (ubytes b)) (str n " bytes"))))
  (testing "a first byte of 1, and bytes that are no text"
    (is (= [1 0 255 195 40 128] (ubytes (binary (byte-array [1 0 -1 -61 40 -128])))))))

(deftest a-sequence-is-its-bytes
  (is (= [1 2 255] (ubytes (binary [1 2 -1]))))
  (is (= (expected 5000) (ubytes (binary (mapv signed (range 5000)))))))

(deftest many-pieces-in-order
  (is (= [1 200 65 66 195 169 7 8 9]
         (ubytes (binary 1 200 "AB" "é" (byte-array [7 8]) (binary 9)))))
  (is (= (binary) (binary "" "" (binary) (byte-array 0) "")))
  (testing "applied over as many pieces as bytes"
    (is (= (expected 5000) (ubytes (apply binary (map signed (range 5000)))))))
  (testing "a surrogate pair split between two pieces is kept as it is"
    (is (= [237 160 189 237 184 128]
           (ubytes (binary (binary 237 160 189) (binary 237 184 128) "" ""))))))

(defn allocated [f]
  (ms/lap!)
  (f)
  (nth (ms/lap-bytes (ms/lap!)) 0))

(deftest a-byte-is-not-copied-again-at-each-step
  (let [a (array-of 8000) v (mapv signed (range 8000))
        ba (allocated (fn [] (binary a)))
        bv (allocated (fn [] (apply binary v)))]
    (println "BINARY-JOIN bytes allocated for 8,000: array" ba "pieces" bv)
    (is (< 8000 ba 8000000) "one byte array")
    (is (< 8000 bv 8000000) "8,000 pieces")))
