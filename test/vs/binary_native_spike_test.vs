;; vs-test-timeout: 300
(ns binary-native-spike-test
  "binary-native spike proofs (docs/binary-native-spike/SPEC.md §4): the native binary leaf
   end to end — construction, the class tests, equality, byte access, the slurp-bytes/spit
   round trip over non-UTF-8 content, and a wasm module carried through the binary path.
   The proof file binary_native_proof_a.bin is left in place on purpose: the spike driver
   hash-compares it against the same bytes generated outside VS."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.wasm :as wasm]))

(deftest bin-class-and-construction
  (let [b (bytes "AB")]
    (is (binary? b))
    (is (not (string? b)))
    (is (not (binary? "AB")))
    (is (not (bytes? b)))                    ;; bytes? stays Clojure's byte-array test
    (is (= b (bytes "A" "B")))               ;; content equality between binaries
    (is (not (= b "AB")))                    ;; never = to the string of the same bytes (D5)
    (is (= (bytes) (bytes "")))
    (is (= 3 (vs.core/rt-bin-len (bytes "abc"))))
    (is (= 65 (vs.core/rt-bin-byte (bytes "ABC") 0)))
    (is (= 66 (vs.core/rt-bin-byte (bytes "ABC") 1)))
    (is (= (bytes "BC") (vs.core/rt-bin-slice (bytes "ABCD") 1 3)))
    (is (= (byte 65) (bytes "A")))           ;; byte answers a one-byte binary
    (is (binary? (byte 0)))))

(deftest bin-pieces
  (is (= (bytes "abcd") (bytes (bytes "ab") "cd")))   ;; binary pieces join with strings
  (is (= (bytes "abcd") (apply bytes ["ab" "cd"])))   ;; the apply path answers binary too
  (is (binary? (apply bytes ["ab"])))
  (let [a (byte-array 2)]
    (aset a 0 104)
    (aset a 1 105)
    (is (= (bytes "hi") (bytes a)))))                 ;; a byte-array piece is copied out

(deftest bin-io-round-trip
  ;; 0x01 lead, NULs, 0xFF, and C3 28 (an invalid UTF-8 pair): not text, must round-trip.
  (let [nasty (bytes (byte 1) (byte 0) (byte 255) (byte 195) (byte 40) "AB" (byte 0))]
    (spit "binary_native_proof_a.bin" nasty)
    (let [back (slurp-bytes "binary_native_proof_a.bin")]
      (is (binary? back))
      (is (= nasty back))
      (is (= 8 (vs.core/rt-bin-len back)))
      (is (= 1 (vs.core/rt-bin-byte back 0)))
      (is (= 255 (vs.core/rt-bin-byte back 2))))
    (testing "the same file through slurp is text: a string, and not = to the binary"
      (let [t (slurp "binary_native_proof_a.bin")]
        (is (string? t))
        (is (not (= t nasty)))))))

(deftest bin-wasm-through-binary-path
  (let [p "test/vs/wasm/foreign/fib.wasm"
        b (slurp-bytes p)
        s (slurp p)]
    (is (binary? b))
    (is (= (vs.core/rt-bin-len b) (.-length s)))                 ;; the string path's byte count
    (is (= (bytes (byte 0) "asm") (vs.core/rt-bin-slice b 0 4))) ;; the wasm magic, off the binary
    (let [m1 (wasm/parse s)
          m2 (wasm/parse (vs.core/rt-bin-str b))]
      (is (= (:nimp m1) (:nimp m2)))
      (is (= (wasm/func-count m1) (wasm/func-count m2))))))
