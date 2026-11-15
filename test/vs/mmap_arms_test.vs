(ns vs-hot-path.mmap-arms-test
  "L20 C5 — the memory arms compiled inline answer what the arms answer by name: a load of an i32 / u8 / u16 / i64 and a
   load-i32 is a program integer (it prints and compares as one), a store answers nil and lands, cas answers the witness,
   add answers the value before. Each is read in a defn whose loop is a rung frame (the rung arm), in a defn of no numeric op
   (the boxed-frame arm) and in a top-level form (the call by name). VS-only: the arms are the cross-process mmap tier's
   (program_runtime.vs MMAP ARMS); the expected values are the arms' own contract.

   MEASURED on the landed builder (main f1be9b6e8, 2026-10-17 ET): every arm a call, PASS — the file pins the values the
   inline arms must keep (a first inline arm answered a small integer as a raw scalar, which printed as a crash)."
  (:require [clojure.test :refer [deftest is]]))

(def w (mmap/reserve! 65536))

(defn rung-read [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (mmap/load-i32 a)) s)))
(defn rung-u8-sum [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (mmap/u8 (+ a i)))) s)))
(defn rung-store [a n] (loop [i 0] (if (< i n) (do (mmap/store-i32! a i) (recur (inc i))) n)))
(defn rung-add [a n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (mmap/add-i32! a 1)) s)))
(defn boxed-read [a] [(mmap/load-i32 a) (mmap/i32 a) (mmap/u8 a) (mmap/u16 a)])

(deftest loads-are-program-integers
  (mmap/store-i32! w 100000)
  (is (= 100000 (rung-read w 3)))
  (is (= [100000 100000 160 34464] (boxed-read w)))
  (is (= "100000" (str (rung-read w 2))))
  (is (= "[100000 100000 160 34464]" (str (boxed-read w))))
  (mmap/store-i32! w 7)
  (is (= "7 7" (str (rung-read w 1) " " (mmap/load-i32 w))))
  (mmap/store-i32! w 0)
  (is (= [0 0 0 0] (boxed-read w)))
  (is (= "0" (str (mmap/load-i32 w)))))

(deftest stores-cas-and-add
  (is (= 5 (rung-store w 5)))
  (is (= 4 (mmap/load-i32 w)))
  (mmap/u8! (+ w 8) 200)
  (mmap/u8! (+ w 9) 55)
  (is (= 255 (rung-u8-sum (+ w 8) 2)))
  (is (= (+ 200 (* 55 256)) (mmap/u16 (+ w 8))))
  (mmap/store-i32! w 0)
  (is (= 4 (rung-add w 5)))
  (is (= 5 (mmap/load-i32 w)))
  (is (= 5 (mmap/cas-i32! w 5 9)))
  (is (= 9 (mmap/load-i32 w)))
  (mmap/i64! (+ w 16) 123456789012)
  (is (= 123456789012 (mmap/i64 (+ w 16)))))

;; A store arm as a statement keeps the frame's answer. MEASURED on the scratch gen-2 of 16bfb15 (an inline store arm in the
;; DSL frame): every one of these answered 2 or 5 — the uni frame gapped and the wext frame's i32 typing read the keyword as a
;; number — while the byte frame, and the arms as calls, answer as Clojure does.
(defn st-loop [a n] (loop [i 0] (if (< i n) (do (mmap/store-i32! a i) (recur (inc i))) :done)))
(defn st-if [a n] (if (< 0 n) (do (mmap/store-i32! a n) :x) :done))
(defn st-u8 [a n] (if (< 0 n) (do (mmap/u8! a 5) :x) :done))
(defn st-i64 [a n] (if (< 0 n) (do (mmap/i64! a 5) :x) :done))
(defn st-str [a n] (loop [i 0] (if (< i n) (do (mmap/i32! a i) (recur (inc i))) "done")))

(deftest a-store-statement-keeps-the-answer
  (is (= :done (st-loop w 3)))
  (is (= 2 (mmap/load-i32 w)))
  (is (= :x (st-if w 3)))
  (is (= :done (st-if w 0)))
  (is (= :x (st-u8 w 3)))
  (is (= :x (st-i64 (+ w 16) 3)))
  (is (= "done" (st-str w 3))))

;; A store arm in value position answers nil, inline as by name. Unit 7 restored the inline stores (their DSL twin's gap was
;; d-mmap-vals-raw's closure); before it, every build that carried them gapped to wext, so their answer in a rung frame was
;; never read.
(defn st-val [a n] (loop [i 0 r 0] (if (< i n) (recur (inc i) (mmap/store-i32! a i)) r)))
(defn st-tail [a n] (+ n 1) (mmap/store-i32! a n))
(defn st-tail8 [a n] (+ n 1) (mmap/u8! a n))

(deftest a-store-answers-nil
  (is (nil? (st-val w 3)))
  (is (= 2 (mmap/load-i32 w)))
  (is (nil? (st-tail w 9)))
  (is (= 9 (mmap/load-i32 w)))
  (is (nil? (st-tail8 w 300)))
  (is (= 44 (mmap/u8 w))))
