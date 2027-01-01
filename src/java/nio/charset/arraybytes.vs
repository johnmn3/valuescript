(ns java.nio.charset.arraybytes
  "A byte[] read as a byte string, for the codec (java.nio.charset.Charset) and String's byte constructors. A namespace of
   its own because it is not marked {:vs/lang true}: in one that is, the index hints do nothing and every index past 65,535
   is a block (MEASURED 2026-12-30, 30,000 elements from 160,000 on: 106 ns a byte and 7 allocations here, 770 ns and
   30,006 there).")

;; the 256 one-byte strings, made once: `byte` makes a new one at each call
(def -byte-strs (mapv vs.core/byte (range 256)))

(defn -read-bytes
  "the `n` bytes of the byte[] `a` from `from` as a byte string written into one block; n at most 32,768"
  [^bytes a ^long from ^long n]
  (let [out (__vs-rt-strleaf n)]
    (loop [i 0]
      (when (< i n)
        (__vs-rt-strput out i (nth -byte-strs (bit-and (aget a (+ from i)) 255)))
        (recur (+ i 1))))
    (vs.core/rt-strleaf-done out)))

(defn -array-bytes
  "the `len` bytes of the byte[] `a` from `offset` as a byte string; nil when the range is not all inside `a`. No vector and
   no string a byte: 32,768 bytes a block, the blocks joined"
  [a offset len]
  (cond
    (or (< offset 0) (< len 0) (> offset (- (alength a) len))) nil
    (= len 0) ""
    (<= len 32768) (-read-bytes a offset len)
    :else
      (loop [k 0 out []]
        (if (< k len)
          (let [m (min 32768 (- len k))]
            (recur (+ k m) (conj out (-read-bytes a (+ offset k) m))))
          (apply bytes out)))))
