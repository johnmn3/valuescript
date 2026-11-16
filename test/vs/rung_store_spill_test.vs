;; rung_store_spill_test.vs — c-speed Unit 1, F3c (jit_wasm.vs w5-store-spill? / w5-emit-mmap-store, vs.wasm.backend d-mmap-store):
;; a store whose value is a rung long but not a long local or an int literal computes the value once, raw, into the i64 scratch.
;; The address is boxed into the i32 scratch t; a value that reads memory over a boxed address writes t itself, so the value is
;; emitted before t is set (and the spill takes only a local or literal address). Each answer here is the store's own contract:
;; the value lands at the address the program named, never at the address its value read from.
;; PLAN.md §3 Unit 1 names this file; the review of F3-rung-rules (2026-11-06) named the read-inside-the-value case.
(ns rung-store-spill-test
  (:require [clojure.test :refer [deftest is testing]]))

(def w (mmap/reserve! 65536))

;; the address and the value's read both boxed params: (mmap/i64! a (+ (mmap/i64 b) 1))
(defn store-from-other [a b n] (loop [i 0] (if (< i n) (do (mmap/i64! a (+ (mmap/i64 b) 1)) (recur (inc i))) :done)))
;; the same at 32 bits (the value wrapped to its i32)
(defn store-from-other-32 [a b n] (loop [i 0] (if (< i n) (do (mmap/i32! a (+ (mmap/i32 b) 1)) (recur (inc i))) :done)))
;; a counter through its own address: each iteration reads and writes the one slot
(defn bump [a n] (loop [i 0] (if (< i n) (do (mmap/i64! a (+ (mmap/i64 a) i)) (recur (inc i))) :done)))
;; a computed address (not a local): the spill does not apply, the operands keep their order
(defn store-off [a b n] (loop [i 0] (if (< i n) (do (mmap/i64! (+ a 8) (* (mmap/i64 b) 2)) (recur (inc i))) :done)))

(deftest the-value-lands-at-the-named-address
  (testing "a value that reads another boxed address"
    (mmap/i64! w 0)
    (mmap/i64! (+ w 64) 41)
    (is (= :done (store-from-other w (+ w 64) 1)))
    (is (= 42 (mmap/i64 w)) "the store lands at a")
    (is (= 41 (mmap/i64 (+ w 64))) "b is only read"))
  (testing "the same at 32 bits"
    (mmap/i32! (+ w 128) 0)
    (mmap/i32! (+ w 192) 99)
    (is (= :done (store-from-other-32 (+ w 128) (+ w 192) 2)))
    (is (= 100 (mmap/i32 (+ w 128))))
    (is (= 99 (mmap/i32 (+ w 192)))))
  (testing "a read and a write of one slot"
    (mmap/i64! (+ w 256) 5)
    (is (= :done (bump (+ w 256) 5)))
    (is (= 15 (mmap/i64 (+ w 256))) "5 + 0+1+2+3+4"))
  (testing "a computed address"
    (mmap/i64! (+ w 320) 0)
    (mmap/i64! (+ w 328) 0)
    (mmap/i64! (+ w 384) 21)
    (is (= :done (store-off (+ w 320) (+ w 384) 1)))
    (is (= 42 (mmap/i64 (+ w 328))))
    (is (= 0 (mmap/i64 (+ w 320))))
    (is (= 21 (mmap/i64 (+ w 384))))))
