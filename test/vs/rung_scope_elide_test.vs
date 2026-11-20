;; rung_scope_elide_test.vs — c-speed Unit 1, F3a: a loop opens no scope per iteration when its memory loads and stores
;; (ops 40-45, 50-55) have pure, unboxed operands (jit_wasm.vs w5-sc-mem-pure?, under w5-sc-pure?; PLAN.md §2.C F3a, §3 Unit 1
;; tests, §4 "Scope elision drops a scope that logged a real allocation"). The rule is strict: a memory arm whose ADDRESS (or
;; stored value) is an allocating call — here (count (str …)): `str` makes a string every iteration — is not pure, so its loop
;; KEEPS its per-iteration scope, and the strings it makes are reclaimed each iteration instead of piling up for the whole loop.
;; A loop whose arms read and write over pure rung operands elides the scope; its answers must not change either.
;; The answers are the program's; the rows run long enough (100,000 iterations, a fresh string each) that a scope dropped from
;; an allocating loop would hold every one of those strings until the frame returns. VS_RUNG=why prints `SCOPE-OPEN <frame> loop
;; first-impure=call:…` for the allocating loops at compile (not asserted here: a compile-time line).
(ns rung-scope-elide-test
  (:require [clojure.test :refer [deftest is testing]]))

(def w (mmap/reserve! 65536))

(defn set-slots! [base a b c d]
  (mmap/i64! base a) (mmap/i64! (+ base 8) b) (mmap/i64! (+ base 16) c) (mmap/i64! (+ base 24) d) :ok)

;; the address is an allocating call: slot (count (str i)) mod 4
(defn read-alloc-addr [base n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mmap/i64 (+ base (* 8 (rem (count (str i)) 4)))))) acc)))
;; a store whose address is an allocating call
(defn write-alloc-addr [base n]
  (loop [i 0] (if (< i n) (do (mmap/i64! (+ base (* 8 (rem (count (str "k" i)) 4))) i) (recur (inc i))) :done)))
;; a store whose VALUE is an allocating call
(defn write-alloc-value [base n]
  (loop [i 0] (if (< i n) (do (mmap/i64! base (count (str i))) (recur (inc i))) :done)))
;; the pure loop (elided): the same slots, the address from (bit-and i 3)
(defn read-pure-addr [base n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mmap/i64 (+ base (* 8 (bit-and i 3)))))) acc)))
(defn bump-pure [base n]
  (loop [i 0] (if (< i n) (do (mmap/i64! (+ base (* 8 (bit-and i 3))) (+ (mmap/i64 (+ base (* 8 (bit-and i 3)))) i)) (recur (inc i))) :done)))

(deftest an-allocating-address-keeps-its-scope
  (set-slots! w 10 20 30 40)
  (testing "reads: digit count 1 -> slot 1 (20), 2 -> 2 (30), 3 -> 3 (40), 4 -> 0 (10), 5 -> 1 (20)"
    (is (= 38900 (read-alloc-addr w 1000)) "10 x 20 + 90 x 30 + 900 x 40")
    (is (= 1928900 (read-alloc-addr w 100000)) "+ 9,000 x 10 + 90,000 x 20"))
  (testing "stores: (count (str \"k\" i)) = digits + 1, so digits 1 -> slot 2, 2 -> 3, 3 -> 0; slot 1 untouched"
    (set-slots! w 0 77 0 0)
    (is (= :done (write-alloc-addr w 1000)))
    (is (= 999 (mmap/i64 w)))
    (is (= 77 (mmap/i64 (+ w 8))))
    (is (= 9 (mmap/i64 (+ w 16))))
    (is (= 99 (mmap/i64 (+ w 24))))
    (is (= :done (write-alloc-addr w 100000)) "the long row: 100,000 strings")
    (is (= [999 9999 99999 99] [(mmap/i64 w) (mmap/i64 (+ w 8)) (mmap/i64 (+ w 16)) (mmap/i64 (+ w 24))])
        "digits 4 -> slot 1 (last 9999), 5 -> slot 2 (last 99999)"))
  (testing "a store whose value allocates"
    (is (= :done (write-alloc-value w 100000)))
    (is (= 5 (mmap/i64 w)) "(count (str 99999))")))

(deftest a-pure-memory-loop-answers-the-same
  (set-slots! w 10 20 30 40)
  (is (= 100 (read-pure-addr w 4)))
  (is (= 2500000 (read-pure-addr w 100000)) "25,000 x (10 + 20 + 30 + 40)")
  (set-slots! w 0 0 0 0)
  (is (= :done (bump-pure w 8)))
  (is (= [4 6 8 10] [(mmap/i64 w) (mmap/i64 (+ w 8)) (mmap/i64 (+ w 16)) (mmap/i64 (+ w 24))]) "0+4, 1+5, 2+6, 3+7"))
