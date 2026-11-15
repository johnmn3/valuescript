(ns host-interop-g11-test
  "HI-G11 — typed-array constructors (MISSING, superseded).

  VSv1: (js/Uint8Array. ...) etc. VSv2: typed arrays are first-class VS values
  (make-array/int-array/long-array/double-array, aget/aset/alength); the js/XArray.
  constructor spellings are gone, and interop with actual JS typed arrays is
  gone with the JS engine (inherent).

  HI-G11-01 (js typed-array ctor gone) is in hi_repl_refusals_test.vs."
  (:require [clojure.test :refer [deftest is testing]])
  (:require-wasm [fixture.counter :as ctr
                  :from "wasm/vectors/counter.wasm"
                  :bind {ctr.inc [i32 -> i32] ctr.reset [-> none] ctr.count [-> i32]}]))

(deftest hi-g11-02-native-typed-arrays-parity
  (testing "VS-native typed arrays round-trip with element-kind fidelity"
    (let [a (int-array 4)]
      (aset a 0 10)
      (aset a 3 -5)
      (is (= 10 (aget a 0)))
      (is (= -5 (aget a 3)))
      (is (= 4 (alength a))))
    (let [d (double-array [1.5 2.5])]
      (is (= 2.5 (aget d 1))))
    (let [l (long-array 2)]
      (aset l 1 1234567890123)
      (is (= 1234567890123 (aget l 1))))))

(deftest hi-g11-03-wasm-ffi-bytes-bridge
  (testing "bytes cross the module boundary through the wasm: FFI memory accessors"
    ;; the foreign module fills 4 bytes at 512; read them back as a VS byte string
    (ctr/mem-write-i32! 512 0x04030201)
    (let [b0 (ctr/mem-read-u8 512)
          b1 (ctr/mem-read-u8 513)
          b2 (ctr/mem-read-u8 514)
          b3 (ctr/mem-read-u8 515)
          s (apply str (map #(str (char %)) [b0 b1 b2 b3]))]
      (is (= [1 2 3 4] [b0 b1 b2 b3]))
      (is (= 4 (count s)))
      (is (= [1 2 3 4] (mapv #(.charCodeAt s %) (range 4)))))))
