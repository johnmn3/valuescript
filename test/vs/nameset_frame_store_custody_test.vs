(ns nameset-frame-store-custody-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.analyzer-scope :as asc]))

;; THE PIN (2026-10-26, the min9 second site).
;;
;; vs.analyzer-scope's -nameset-add stores a name into the set's frame in place:
;; (frame-set-slot-string s i k). The name k is a fresh temporary in the caller
;; (minted by (str "def-" i) inside the adding loop). The frame must HOLD what it
;; stores — the store is a custody transfer — or the leaf's last counted hold is
;; the caller's, and when the caller's iteration scope drops it the leaf is freed
;; while the set still points at it: the slot dangles, later reads surface −1 or
;; a recycled block's bytes, and the first growth add's rehash walks the garbage
;; (min9: nsc-new + 200× nsc-add-def! traps inside the 9th add, fault at
;; 0x10000000f, on the shipped pair and on the eval-ir-fixed pair fb04da84).
;;
;; MEASURED on the shipped pair (probe12: the loop below, then raw slot reads):
;; count=5 correct, but of slots 1–8 only slot 2 held its name; slots 1,3,4,6
;; read −1 and 5,7,8 read 0 — from add #2 the stored leaves were already dead.
;; A let chain of the same adds (no loop) stored clean, and holding each name in
;; an outside atom across the loop kept every slot correct — the missing hold is
;; in the compiled -nameset-add: its checked-in record was minted by the pre-L24
;; builder (the collective builds' 854a52b561e3) whose emitter lowers the frame
;; store to a raw i32.store with no scope imports at all, while the runtime
;; enforces L24 scope custody. The current builder compiles the same source
;; through r.ss (pg_frame_store — the frame holds the new value), and a pair
;; linked from those records passes this pin; the raw-store records fail it.

(deftest nameset-loop-adds-keep-their-names
  (testing "8 loop adds of fresh computed names: count, membership, no dead slots"
    (let [s (loop [i 0 s 0]
              (if (< i 8)
                (recur (+ i 1) (asc/-nameset-add s (str "def-" i)))
                s))]
      (is (= 8 (frame-slot-int s 0)))
      (doseq [j (range 8)]
        (is (true? (asc/-nameset-has? s (str "def-" j)))))
      (doseq [slot (range 1 9)]
        (is (not= -1 (frame-slot-offset s slot)))))))

(deftest nsc-growth-adds-keep-their-names
  (testing "nsc-new + 40 nsc-add-def! (past the 9th-add growth): membership reads back"
    (let [nsc (asc/nsc-new nil)]
      (doseq [i (range 40)]
        (asc/nsc-add-def! nsc (str "def-" i)))
      (asc/nsc-add-def! nsc "a-much-longer-present-name-for-the-probe")
      (is (true? (asc/nsc-defs-has? nsc "def-0")))
      (is (true? (asc/nsc-defs-has? nsc "def-39")))
      (is (true? (asc/nsc-defs-has? nsc "a-much-longer-present-name-for-the-probe")))
      (is (false? (asc/nsc-defs-has? nsc "absent-name"))))))
