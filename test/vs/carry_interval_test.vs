(ns carry-interval-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.region :as vm]))

;; A loop that carries a heap value (here a vector) beside a local read from memory, near jit_wasm.vs's w5-cxmark
;; (8659cf2600). Until 2026-12-02 a carried slot's keep-index key was (- -30000000 slot), F3r's interval-floor key
;; (w5-rng-lo-key), so a recur read an interval's floor as its keep index and the kernel's tally_keep_set trapped
;; `unreachable` (its capacity guard) — vs.base.atom's read-coll over every eve list. This file is NOT that trap's pin:
;; it passes on the unfixed pairs too (MEASURED 2026-12-02: 6:22 PM ET on fa6ad04c38609363, 8:30 PM ET on
;; ff7d2555465f66ff), because its node offset feeds only `+`, so the emitter never carries it as a slab offset and the two
;; keys never meet. The trap's pin is eve_disk_block_test.vs `lists-read-back` (vs-eve-host). The nodes live in a window
;; of plain memory (vm/scratch!: no host, no file), so this runs under `vs test`.

(defn- write-list!
  "xs as linked nodes in the window at a: node k at a+16+16k is [next][value], the header's +8 the head, -1 the end."
  [a xs]
  (let [n (count xs)]
    (mmap/store-i32! (+ a 8) (if (zero? n) -1 16))
    (dotimes [k n]
      (let [o (+ 16 (* 16 k))]
        (mmap/store-i32! (+ a o) (if (= k (dec n)) -1 (+ o 16)))
        (mmap/store-i32! (+ a o 4) (nth xs k))))
    n))

(defn- read-list
  "read-coll's list arm: a loop carrying the node offset (a memory read), a count and the values read so far."
  [a cnt]
  (loop [p (mmap/i32 (+ a 8)) i 0 acc []]
    (if (or (>= i cnt) (= p -1))
      (apply list acc)
      (let [b (+ a p)] (recur (mmap/i32 b) (inc i) (conj acc (mmap/i32 (+ b 4))))))))

(deftest a-loop-carrying-a-vector-beside-a-memory-read
  (let [a (:addr (vm/scratch! 65536))]
    (testing "a list's nodes read back through a carried vector"
      (is (= '(1 2 3) (read-list a (write-list! a [1 2 3]))))
      (is (= '(7) (read-list a (write-list! a [7]))))
      (is (= '() (read-list a (write-list! a [])))))
    (testing "a longer one: every value kept across every recur"
      (is (= (range 100) (read-list a (write-list! a (vec (range 100)))))))))
