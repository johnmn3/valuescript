(ns records-protocols-test
  (:require [clojure.test :refer [deftest is testing]]))

;; defrecord / deftype / defprotocol at top level and in expression position. Regressions covered: every form in
;; expression position once failed to compile (rc 77), an inline method read its bare fields as 0, `(.x t)` tripped,
;; same-name method specs kept only the last arity, and `satisfies?` / `instance?` tripped.

(defprotocol Shape
  (area [s])
  (scale [s k]))
(defrecord Rect [w h]
  Shape
  (area [_] (* w h))
  (scale [_ k] (->Rect (* w k) (* h k))))
(defrecord Sq [s] Shape (area [this] (* s s)) (scale [this k] (->Sq (* s k))))
(deftype Pt [x y])

(defprotocol Arity (f1 [x] [x y]))
(defrecord Ar [a] Arity (f1 [this] a) (f1 [this y] (+ a y)))

(defprotocol Shadow (sh [x a]))
(defrecord Sh [a] Shadow (sh [this a] a))

(defprotocol Kind (kind [x]))
(extend-protocol Kind
  nil (kind [_] :nil)
  String (kind [_] :s)
  number (kind [x] (inc x)))

(defn- in-defn [] (defrecord Local [x]) (:x (->Local 5)))
(defn- proto-in-defn [] (defprotocol Tens (tens [x])) (extend-type number Tens (tens [x] (* x 10))) (tens 4))

(deftest top-level-records-and-types
  (is (= 24 (area (scale (->Rect 2 3) 2))))
  (is (= 9 (area (->Sq 3))))
  (is (= 6 (:w (scale (->Rect 3 4) 2))))
  (is (= [1 4] (vec (map area [(->Sq 1) (->Sq 2)]))))
  (is (= 5 (.x (->Pt 5 6))))
  (is (= 6 (.-y (->Pt 5 6))))
  (is (= 2 (:h (map->Rect {:w 1 :h 2}))))
  (is (= 0 (:depth (map->Rect {:w 1 :h 2}) 0)))
  (is (= (->Sq 1) (->Sq 1)))
  (is (= 7 (:s (assoc (->Sq 1) :s 7)))))

(deftest protocol-surface
  (is (= [1 3] [(f1 (->Ar 1)) (f1 (->Ar 1) 2)]))
  (is (= 5 (sh (->Sh 1) 5)))
  (is (= [:nil :s 5] [(kind nil) (kind "a") (kind 4)]))
  (is (true? (satisfies? Shape (->Sq 1))))
  (is (false? (satisfies? Shape 5)))
  (is (true? (instance? Sq (->Sq 1))))
  (is (false? (instance? Sq {:s 1})))
  (is (false? (instance? Sq (->Rect 1 1)))))

;; A deftype's ref fields sit one 64-byte slot apart (ExtCID v3, invariant D). A field read compiled against the layout
;; (macros.vs -leg-layout: `.-f`, `.f`, a method body's bare field) must find field i where sstruct.vs shape_register put
;; it; at the v2 width (256) every field past the first read stale bytes past its slot: nil, or a slot naming no page.
(defprotocol Third (third-of [x]))
(deftype Tri [a b c] Third (third-of [_] c))

(deftest fields-past-the-first
  (is (= [1 "b" :c] (let [t (->Tri 1 "b" :c)] [(.-a t) (.-b t) (.-c t)])))
  (is (= ["b" :c] (let [t (->Tri 1 "b" :c)] [(.b t) (.c t)])))
  (is (= :c (third-of (->Tri 1 "b" :c))))
  (is (= [2 [3 4]] (let [t (->Tri 1 2 [3 4])] [(.-b t) (.-c t)]))))

(deftest expression-position
  (is (= 5 (do (defrecord R1 [x]) (:x (->R1 5)))))
  (is (= 5 (do (deftype T1 [x]) (.-x (->T1 5)))))
  (is (= 9 (do (defprotocol P1 (a1 [this])) (defrecord S1 [s] P1 (a1 [this] (* s s))) (a1 (->S1 3)))))
  (is (= 2 (do (defprotocol P2 (f2 [x])) (deftype T2 [a] P2 (f2 [this] (inc a))) (f2 (->T2 1)))))
  (is (= 3 (let [k 3] (do (defrecord R3 [x]) (:x (->R3 k))))))
  (is (= 5 (in-defn)))
  (is (= 40 (proto-in-defn))))
