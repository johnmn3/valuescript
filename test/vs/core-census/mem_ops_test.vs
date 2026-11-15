;; gaps: CC-MEM-02 CC-MEM-03 CC-MEM-04 CC-MEM-05 CC-MEM-06 CC-MEM-07 CC-MEM-08 CC-MEM-09 CC-MEM-10 CC-MEM-11 CC-MEM-12 CC-MEM-13 CC-REN-08 CC-REN-09 · constraints: C8 C9
;;
;; C8: every wasm-memory-read/write-* width, sign and byte order answers VSv1's value. VSv1
;; (1b37d45e:src/vs/runtime.js:2510-2586, the rows :2652-2673): a DataView over the memory, little-endian; the stores
;;   u8  setUint8(v & 0xff)           s8  setInt8(v << 24 >> 24)        u16 setUint16(v & 0xffff)
;;   s16 setInt16(v << 16 >> 16)      u32 setUint32(v >>> 0)            s32 setInt32(v | 0)
;;   u64 setBigUint64(BigInt(v))      s64 setBigInt64(BigInt(v))        f32 setFloat32(+v)   f64 setFloat64(+v)
;; -- setBigUint64 stores BigInt(v) modulo 2^64, so u64 of -1 stores all ones; the reads answer u64/s64 as BigInts
;; (getBigUint64 / getBigInt64), f32 the float widened to a double. Each write answers its width in bytes.
;; C9: narrow and wide ops share one address space (a u32 read back as four u8s, little-endian).
;; The mem operand: nil is the program's scratch window (core.vs wasm-mem-base).
;;
;; RED on the committed builder: wasm-memory-read-f32 / -write-f32 are not rows (CC-REN-08/09), and
;; wasm-memory-write-u64 stores -1 as 0x00000000FFFFFFFF (its high half is `(quot -1 2^32)` = 0).
(ns mem-ops-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest mem-u8-roundtrip
  (is (= 1 (wasm-memory-write-u8 nil 0 255)))
  (is (= 255 (wasm-memory-read-u8 nil 0)))
  (wasm-memory-write-u8 nil 0 511)
  (is (= 255 (wasm-memory-read-u8 nil 0)) "the store keeps the low 8 bits"))

(deftest mem-s8-roundtrip
  (is (= 1 (wasm-memory-write-s8 nil 0 -1)))
  (is (= -1 (wasm-memory-read-s8 nil 0)))
  (is (= 255 (wasm-memory-read-u8 nil 0)))
  (wasm-memory-write-s8 nil 0 200)
  (is (= -56 (wasm-memory-read-s8 nil 0))))

(deftest mem-u16-roundtrip
  (is (= 2 (wasm-memory-write-u16 nil 0 65535)))
  (is (= 65535 (wasm-memory-read-u16 nil 0)))
  (wasm-memory-write-u16 nil 0 131071)
  (is (= 65535 (wasm-memory-read-u16 nil 0)) "the store keeps the low 16 bits (CC-MEM-10)"))

(deftest mem-s16-roundtrip
  (is (= 2 (wasm-memory-write-s16 nil 0 -2)))
  (is (= -2 (wasm-memory-read-s16 nil 0)))
  (is (= 65534 (wasm-memory-read-u16 nil 0)) "sign-extended store, read unsigned (CC-MEM-11)")
  (wasm-memory-write-s16 nil 0 32768)
  (is (= -32768 (wasm-memory-read-s16 nil 0))))

(deftest mem-u32-roundtrip
  (is (= 4 (wasm-memory-write-u32 nil 0 2864434397)))
  (is (= 2864434397 (wasm-memory-read-u32 nil 0)))
  (is (= -1430532899 (wasm-memory-read-s32 nil 0))))

(deftest mem-s32-roundtrip
  (is (= 4 (wasm-memory-write-s32 nil 0 -7)))
  (is (= -7 (wasm-memory-read-s32 nil 0)))
  (is (= 4294967289 (wasm-memory-read-u32 nil 0))))

(deftest mem-u64-roundtrip
  (is (= 8 (wasm-memory-write-u64 nil 0 18446744073709551615N)))
  (is (= 18446744073709551615N (wasm-memory-read-u64 nil 0)))
  (wasm-memory-write-u64 nil 0 4294967296)
  (is (= 4294967296 (wasm-memory-read-u64 nil 0)))
  (is (= [0 0 0 0 1 0 0 0] (mapv (fn [i] (wasm-memory-read-u8 nil i)) (range 8)))))

(deftest mem-u64-neg-roundtrip
  (wasm-memory-write-u64 nil 0 -1)
  (is (= 18446744073709551615N (wasm-memory-read-u64 nil 0)) "BigInt(-1) stored modulo 2^64: all ones")
  (is (= -1 (wasm-memory-read-s64 nil 0)))
  (wasm-memory-write-u64 nil 0 -4294967296)
  (is (= 18446744069414584320N (wasm-memory-read-u64 nil 0))))

(deftest mem-s64-roundtrip
  (is (= 8 (wasm-memory-write-s64 nil 0 -2)))
  (is (= -2 (wasm-memory-read-s64 nil 0)))
  (is (= 18446744073709551614N (wasm-memory-read-u64 nil 0)))
  (wasm-memory-write-s64 nil 0 9223372036854775807)
  (is (= 9223372036854775807 (wasm-memory-read-s64 nil 0))))

(deftest mem-f32-roundtrip
  (is (= 4 (wasm-memory-write-f32 nil 0 1.5)))
  (is (= 1.5 (wasm-memory-read-f32 nil 0)))
  (wasm-memory-write-f32 nil 0 0.1)
  (is (= 0.10000000149011612 (wasm-memory-read-f32 nil 0)) "stored as a 32-bit float, read widened")
  (is (= [0 0 192 63] (do (wasm-memory-write-f32 nil 0 1.5) (mapv (fn [i] (wasm-memory-read-u8 nil i)) (range 4))))
      "1.5f is 0x3FC00000, little-endian"))

(deftest mem-f64-roundtrip
  (is (= 8 (wasm-memory-write-f64 nil 0 0.1)))
  (is (= 0.1 (wasm-memory-read-f64 nil 0))))

(deftest mem-little-endian
  (wasm-memory-write-u32 nil 0 16909060)
  (is (= [4 3 2 1] (mapv (fn [i] (wasm-memory-read-u8 nil i)) (range 4))) "a u32 read back as four u8s (C9)")
  (doseq [[i b] [[0 0xDD] [1 0xCC] [2 0xBB] [3 0xAA]]] (wasm-memory-write-u8 nil i b))
  (is (= 2864434397 (wasm-memory-read-u32 nil 0)) "four u8s read back as a u32")
  (is (= 0xCCDD (wasm-memory-read-u16 nil 0)))
  (is (= 0xAABB (wasm-memory-read-u16 nil 2))))

(deftest mem-unaligned
  (wasm-memory-write-u32 nil 3 305419896)
  (is (= 305419896 (wasm-memory-read-u32 nil 3)))
  (wasm-memory-write-u16 nil 7 4660)
  (is (= 4660 (wasm-memory-read-u16 nil 7)))
  (wasm-memory-write-s64 nil 5 -123456789012)
  (is (= -123456789012 (wasm-memory-read-s64 nil 5)))
  (wasm-memory-write-f64 nil 9 2.5)
  (is (= 2.5 (wasm-memory-read-f64 nil 9))))

(deftest mem-wide-ops-are-functions
  (testing "C9: the u32/s32/f64 rows are functions, not the link's trap stubs"
    (is (fn? wasm-memory-read-u32))
    (is (fn? wasm-memory-write-u32))
    (is (fn? wasm-memory-read-s32))
    (is (fn? wasm-memory-read-f64))
    (is (fn? wasm-memory-read-f32))
    (is (fn? wasm-memory-write-f32))))
