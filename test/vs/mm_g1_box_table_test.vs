;; vs-test-timeout: 180
;; mm_g1_box_table_test.vs — model-migration P6 "split the box table" (G1 census V12; D2-43, Act 2's lane
;; claude/mm-act2-g1-interns). The box table (the 32 KB block at slab cell 65532) held, beside its box memos, words that
;; belong to ONE THREAD: rand's splitmix64 state (+32808), the reader's number mark (+32800), the math context
;; with-precision sets (+32816 / +32820), the STM transaction in force (+32828) and a foreign thread's binding base
;; (+32832). They are ThreadUnsafe_ globals of the kernel instance now (kernel thread_word.vs), one per thread.
;;
;; The behavior deftests hold on any pair, before the train carries the change and after: what rand, with-precision,
;; read-string, dosync, a future, the canonical boxes, chars, printing and the memos answer. `thread-words-left-the-box-table`,
;; `box-table-is-built-whole` and `memo-tables-left-the-box-table` are the structural receipts, one per part (1 of 3,
;; 2 of 3, 3 of 3): they read RED on a pair whose program runtime predates the change and GREEN once the train's pair
;; carries it.
;;
;; Run: vs test mm_g1_box_table
(ns mm-g1-box-table-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest rand-draws-in-the-unit-interval
  (testing "rand answers doubles in [0, 1), rand-int in its range, and a thousand draws are not one value"
    (let [xs (vec (repeatedly 1000 rand))]
      (is (every? (fn [x] (and (>= x 0) (< x 1))) xs))
      (is (< 900 (count (set xs))))
      (is (every? (fn [i] (and (>= i 0) (< i 5))) (repeatedly 200 #(rand-int 5)))))))

(deftest with-precision-rounds-and-restores
  (testing "with-precision rounds a BigDecimal quotient to its precision inside the body, nests, and restores the
            context on the way out (a non-terminating quotient then throws again)"
    (is (= 0.333M (with-precision 3 (/ 1M 3))))
    (is (= 0.33333M (with-precision 5 (/ 1M 3))))
    (is (= [0.3M 0.333M] (with-precision 3 [(with-precision 1 (/ 1M 3)) (/ 1M 3)])))
    (is (= 0.25M (/ 1M 4)))
    (is (thrown? ArithmeticException (/ 1M 3)))))

(deftest read-string-reads-numbers
  (testing "read-string under its number mark reads integers, doubles and ratios, and the mark is restored after"
    (is (= 42 (read-string "42")))
    (is (= 1.5 (read-string "1.5")))
    (is (= [1 2 3] (read-string "[1 2 3]")))
    (is (= 42 (read-string "42")))))

(deftest a-transaction-and-a-future
  (testing "dosync commits its ref writes and leaves no transaction in force; a future's body answers on deref"
    (let [r (ref 0)]
      (dosync (alter r inc) (alter r inc))
      (is (= 2 @r))
      (dosync (ref-set r 10))
      (is (= 10 @r)))
    (is (= 3 @(future (+ 1 2))))))

(deftest thread-words-left-the-box-table
  (testing "rand and with-precision write no word of the box table (cell 65532's block): +32808 (rand's state) and
            +32816 (the precision) stay 0"
    (is (number? (rand)))
    (let [t (mmap/i32 65532)]
      (is (not= 0 t) "the box table is published")
      (when (not= 0 t)
        (is (= 0 (mmap/i32 (+ t 32808))) "rand's state is not in the box table")
        (is (= 0 (mmap/i32 (+ t 32812))) "nor its high word")
        ;; read INSIDE the body: with-precision restores the word on its way out, so a read after it cannot tell
        (is (= 0 (with-precision 3 (mmap/i32 (+ t 32816)))) "the precision in force is not in the box table")))))

;; ── V12 (2 of 3): the box table is an INIT-ONCE CONSTANT TABLE ($bc_build: every small INT32 / FLOAT64 box, both BOOLs,
;; NIL and the 128 ASCII chars made before its one publish, never written after), and *out*'s interned name and the
;; standard streams sit in set-once header cells (588; 536 / 540 / 544) ──

(deftest box-constants-answer
  (testing "the canonical booleans, nil, small numbers and ASCII chars answer as before; printing reaches *out*"
    (is (identical? true (= 1 1)))
    (is (identical? false (= 1 2)))
    (is (nil? (when (= 1 2) 1)))
    (is (= 4095 (+ 4000 95)))
    (is (= 2.0 (+ 1.0 1.0)))
    (is (identical? \a (first "abc")))
    (is (identical? (char 97) \a))
    (is (= "hi\n" (with-out-str (println "hi"))))))

(deftest box-table-is-built-whole
  (testing "every small INT32 / FLOAT64 slot and every ASCII char slot holds its block even for a value no program boxed
            (the addresses are computed past 4,095 so this test boxes none of them), and *out*'s name sits in cell 588 —
            red on a pair whose program runtime fills the table lazily (V12)"
    (is (= \b (first "bcd")))
    (is (= "x" (with-out-str (print "x"))))
    (let [t (mmap/i32 65532)]
      (is (not= 0 (mmap/i32 (+ t 16372))) "the INT32 box of 4093")
      (is (not= 0 (mmap/i32 (+ t 32756))) "the FLOAT64 box of 4093.0")
      (is (not= 0 (mmap/i32 (+ (mmap/i32 (+ t 32792)) 504))) "the char of byte 126")
      (is (not= 0 (mmap/i32 588)) "*out*'s interned name in its set-once cell"))))

;; ── V12 (3 of 3): the four direct-mapped memos ($bdm, the DOUBLE and LONG literal caches, $fnval) are THIS THREAD's
;; tables (kernel thread_word.vs ThreadUnsafe_THW_MEMO_*; program_runtime.vs $tmemo), no longer tables hung off the box
;; table and written in place by every thread ──

(deftest memos-answer-on-this-thread
  (testing "values past the small-int table box and compare as before, and a fn read as a value by name is one block on
            this thread (Clojure: (identical? conj conj))"
    (is (= 70000 (+ 69999 1)))
    (is (= [70001 70001] (vec (repeat 2 (+ 70000 1)))))
    (is (identical? conj conj))
    (is (= inc inc))
    (is (= 2.5 (+ 1.25 1.25)))
    (is (= 123456789012 (* 123456789012 1)))))

;; +32776, $bdm's word before V12, is THE WIDE TABLE's publish word since 2026-11-22 (program_runtime.vs $bc_wide: one
;; permanent INT32 box per value of -1024..-1 and 4096..65535, 62,464 slots, each CAS-filled once and never written
;; after) — an init-once table like the box table itself, not a memo written in place. So the word is 0 or that table:
;; every filled slot holds the box of its own value (an INT32 box's payload at +16), which $bdm's [value][box] entries
;; would not.
(defn- wide-slot-value [i] (if (< i 1024) (- i 1024) (+ i 3072)))

(defn- wide-slots-misplaced [w]
  (loop [i 0 bad 0]
    (if (< i 62464)
      (let [b (mmap/i32 (+ w (* 4 i)))]
        (recur (inc i) (if (and (not= 0 b) (not= (wide-slot-value i) (mmap/i32 (+ b 16)))) (inc bad) bad)))
      bad)))

(deftest memo-tables-left-the-box-table
  (testing "after big ints are boxed and a core fn is read as a value, the box table's $fnval word (+32784) stays 0 and
            its +32776 word is 0 or the wide table, never $bdm's — red on a pair whose memos hang off the box table (V12)"
    (is (= 80000 (+ 79999 1)))
    (is (= 5000 (+ 4999 1)))
    (is (fn? conj))
    (let [t (mmap/i32 65532)
          w (mmap/i32 (+ t 32776))]
      (when (not= 0 w)
        (is (= 0 (wide-slots-misplaced w)) "+32776 names the wide table, every slot its own value's box — not $bdm's"))
      (is (= 0 (mmap/i32 (+ t 32784))) "$fnval's table is not in the box table"))))
