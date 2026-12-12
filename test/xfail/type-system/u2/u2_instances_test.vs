;; gaps: TS-U2.14
(ns u2-instances-test
  "U2 step 4 piece 2, THE INSTANCES' writers (src/vs/jit/runtime_abi.vs THE INSTANCES, src/vs/jit_wasm.vs
   w5-emit-typed-instance; docs/type-system/U2-unboxing.md §2.2 (c)): what a def's typed signatures add to its frame —
   the functypes after the frame's type table and their byte count, the function section's type indices after the
   frame's own, the export section with `fn$t<k>` after `$entry` (and the row's four entries), and the instance's body,
   the boxing adapter over $entry. Bytes are read back from the 'WBUF' record as wbuf_record_test.vs reads them.
   Red until the pair carries piece 2: the compiler's namespaces a test requires are the pair's, and this tree's
   runtime_abi.vs / jit_wasm.vs reach a pair only through a probe pair or the landing."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit.runtime-abi :as ra]
            [vs.jit.wasm-builder :as wb]
            [vs.jit-wasm :as jw]))

(defn- slab-bytes [mb]
  (let [n (wb/-wasm-buffer-slab-len mb)]
    (loop [i 0 acc []]
      (if (< i n) (recur (inc i) (conj acc (wb/-wasm-buffer-slab-byte-at mb i))) acc))))

(def ll [["long" "long"] "long"])
(def dd [["double" "double"] "double"])

(deftest the-functypes
  (testing "a signature's functype: the params at their valtypes -> (i32 the tag, the result's valtype)"
    (is (= [[[0x7e 0x7e] [0x7f 0x7e]] [[0x7c 0x7c] [0x7f 0x7c]]] (ra/typed-functypes [] [ll dd])))
    (is (= [[[] [0x7f]] [[0x7f] [0x7f 0x7e]]] (ra/typed-functypes [[[] [0x7f]]] [[["any"] "long"]])))
    (is (= [[[] [0x7f]]] (ra/typed-functypes [[[] [0x7f]]] []))))
  (testing "the bytes they add to a type section, and those bytes in place"
    (is (= 14 (ra/typed-ft-size [ll dd])))
    (is (= 0 (ra/typed-ft-size [])))
    (let [mb (wb/wasm-buf-new)]
      (ra/typed-ft! mb [ll])
      (is (= [0x60 2 0x7e 0x7e 2 0x7f 0x7e] (slab-bytes mb))))))

(deftest the-function-section
  (testing "the frame's own type indices, then one per signature from the table's count"
    (is (= [5 3 4 5 6 11 12] (ra/typed-fidx [5 3 4 5 6] 11 [ll dd])))
    (is (= [4 9] (ra/typed-fidx '(4) 9 [ll])))
    (is (= [4] (ra/typed-fidx [4] 11 [])))))

(deftest the-exports
  (testing "$entry at efi, then fn$t<k> after it"
    (let [mb (wb/wasm-buf-new)]
      (ra/typed-export-section mb 23 false [ll])
      (is (= [0x07 18 2
              6 0x24 0x65 0x6e 0x74 0x72 0x79 0 23
              5 0x66 0x6e 0x24 0x74 0x30 0 24]
             (slab-bytes mb)))))
  (testing "with the row's four entries, fn$t<k> after invoke.d3"
    (let [mb (wb/wasm-buf-new)
          _ (ra/typed-export-section mb 25 true [ll dd])
          bs (slab-bytes mb)]
      (is (= [0x07 74 7] (subvec bs 0 3)))
      (is (= [5 0x66 0x6e 0x24 0x74 0x30 0 30 5 0x66 0x6e 0x24 0x74 0x31 0 31] (subvec bs 60)))
      (is (= 76 (count bs))))))

(deftest the-instance-body
  (testing "the boxing adapter: i32.const 1 (the tag), the args, call $entry, the handle widened for a scalar result"
    (let [mb (wb/wasm-buf-new)]
      (jw/w5-emit-typed-instance mb [["any"] "any"] 23)
      (is (= [0x88 0x80 0x80 0x80 0x00   0x00 0x41 1 0x20 0 0x10 23 0x0b] (slab-bytes mb))))
    (let [mb (wb/wasm-buf-new)]
      (jw/w5-emit-typed-instance mb [["any" "any"] "long"] 23)
      (is (= [0x8b 0x80 0x80 0x80 0x00   0x00 0x41 1 0x20 0 0x20 1 0x10 23 0xad 0x0b] (slab-bytes mb))))
    (let [mb (wb/wasm-buf-new)]
      (jw/w5-emit-typed-instance mb [["any"] "double"] 23)
      (is (= [0x8a 0x80 0x80 0x80 0x00   0x00 0x41 1 0x20 0 0x10 23 0xad 0xbf 0x0b] (slab-bytes mb))))))
