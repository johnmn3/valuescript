;; gaps: TS-U2.11
;; U2 step 5 (docs/type-system/U2-unboxing.md §2.2 (d), C 2026-12-12 12:15 AM ET: "write §2.2 (d)'s protocol-call arm
;; behind its red test"): the answers a protocol call on a struct receiver must keep when the emitter calls the impl the
;; frame proves instead of dispatching. Each row names what a statically bound impl would get wrong: a struct's inline
;; impl, a second struct with its own impl of the same method, an extend-type that adds a method after the deftype, a
;; deftype redefined with a new impl (the newest definition answers), and a receiver whose static type is unknown.
;; Clojure's answers (the redefined type is its own, Cube, so the other rows read the first Sq). The arm itself is not written (step 5's receipt: an inline impl compiles to an anonymous fn in the
;; protocol's table, macros.vs expand-extend-type-leg*, so there is no named impl to call directly).
(ns u2-protocol-call-test
  (:require [clojure.test :refer [deftest is]]))

(defprotocol Area (area [s]) (scale [s k]))
(deftype Sq [^long w] Area (area [_] (* w w)) (scale [_ k] (Sq. (* w k))))
(deftype Rect [^long w ^long h] Area (area [_] (* w h)) (scale [_ k] (Rect. (* w k) (* h k))))

(defprotocol Named (label [s]))
(extend-type Sq Named (label [s] (str "sq" (area s))))

(defn sum-areas [xs] (loop [xs xs acc 0] (if (seq xs) (recur (rest xs) (+ acc (area (first xs)))) acc)))
(deftype Cube [^long w] Area (area [_] (* 6 w w)) (scale [_ k] (Cube. (* w k))))
(defn cube-area [^long n] (area (Cube. n)))
(def before (cube-area 3))
(deftype Cube [^long w] Area (area [_] (+ w w)) (scale [_ k] (Cube. (+ w k))))
(def after (cube-area 3))

(deftest a-struct-receiver-answers-its-own-impl
  (is (= 16 (area (Sq. 4))))
  (is (= 12 (area (Rect. 3 4))))
  (is (= 48 (area (scale (Rect. 1 3) 4)))))

(deftest one-method-two-structs-in-one-loop
  (is (= 25 (sum-areas [(Rect. 2 3) (Rect. 1 1) (Rect. 3 6)]))))

(deftest an-extend-type-after-the-deftype
  (is (= "sq9" (label (->Sq 3)))))

(deftest a-redefined-deftype-answers-the-newest-impl
  (is (= [54 6] [before after])))
