;; vs-test-tier: interp
;; rung_frame_read_test.vs — THE FRAME READ IN THE RUNG (jit_wasm.vs ops 79 / 80 and w5-emit-rung-frame, vs.wasm.backend
;; d-rung-frame): (frame-slot-int h i) and (frame-count h) are typed long in a frame that does Clojure's arithmetic, so a
;; compare, a sum or a binding of one needs no box. The values are the slab's i32 words, sign-extended.
(ns rung-frame-read-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]))

(def TK 0x52465244)   ;; 'RFRD' — a typekey nothing dispatches on

(defn- frame-of [ws]
  (let [b (frame-create TK (count ws))]
    (loop [i 0] (when (< i (count ws)) (frame-set-slot-int b i (nth ws i)) (recur (inc i))))
    b))
(defn- sum-slots [b] (let [n (frame-count b)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (frame-slot-int b i))) acc))))
(defn- find-word [b w] (let [n (frame-count b)] (loop [i 0] (if (< i n) (if (= (frame-slot-int b i) w) i (recur (inc i))) -1))))
(defn- slot-at [b m] (+ 0 (frame-slot-int b (get m :i))))
(defn- copy-slots [b] (let [n (frame-count b) c (frame-create TK n)]
                        (loop [i 0] (if (< i n) (do (frame-set-slot-int c i (frame-slot-int b i)) (recur (inc i))) c))))

(deftest slab-words-as-longs
  (let [ws [1 -1 70000 2147483647 -2147483648 0] b (frame-of ws)]
    (is (= 6 (frame-count b)))
    (is (= (reduce + ws) (sum-slots b)) "sign-extended, no wrap at 32 bits")
    (is (= [0 1 2 3 4 5 -1] (mapv (fn [w] (find-word b w)) [1 -1 70000 2147483647 -2147483648 0 9])))
    (is (= 70000 (slot-at b {:i 2})) "an index that is a boxed value")
    (is (= (reduce + ws) (sum-slots (copy-slots b))) "a word read and stored back")
    (is (= TK (+ 0 (frame-slot-int b -6))) "a negative literal slot: the header")))

;; the typing itself, on the emitter: the two names are rung ops, and only at their own arity
(deftest the-names-are-rung-ops
  (is (= 79 (jw/w5-rung-opname "frame-slot-int")))
  (is (= 80 (jw/w5-rung-opname "frame-count")))
  (is (= 0 (jw/w5-rung-opname "frame-slot-offset")) "a value read is no number"))
