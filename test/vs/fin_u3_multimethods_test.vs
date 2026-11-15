(ns fin-u3-multimethods-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 3 — multimethods as clojure.lang.MultiFn dispatches (core.vs "UP1 FINISH, unit 3"; macros.vs
;; expand-defmulti): hierarchies (the global one and a :hierarchy reference, read at each call), prefer-method / prefers,
;; a custom :default, the "neither is preferred" ambiguity, remove-all-methods, get-method through the hierarchy, and
;; defmulti's defonce. Every expectation is JVM Clojure 1.12.0's, read on the work's box. Before (MEASURED on the UP1
;; final collation's builder, 570ba338): every non-exact dispatch "No method in multimethod", prefer-method a trip,
;; prefers / remove-all-methods unresolved, a second defmulti emptying the methods.

(derive :fu3/sq :fu3/shape)
(defmulti fu3-hmm identity)
(defmethod fu3-hmm :fu3/shape [_] :is-shape)

(def fu3-hh (atom (derive (make-hierarchy) :c :p)))
(defmulti fu3-cmm identity :hierarchy fu3-hh)
(defmethod fu3-cmm :p [_] :parent)
(defmethod fu3-cmm :default [_] :d)

(defmulti fu3-classify :type :default :other)
(defmethod fu3-classify :a [_] :alpha)
(defmethod fu3-classify :other [_] :unknown)

(derive :fu3/sq2 :fu3/rect)
(derive :fu3/sq2 :fu3/shape2)
(defmulti fu3-pm identity)
(defmethod fu3-pm :fu3/rect [x] :rect)
(defmethod fu3-pm :fu3/shape2 [x] :shape)

(defmulti fu3-dm identity)
(defmethod fu3-dm :a [_] :hit)
(defmulti fu3-dm identity)

(defmulti fu3-ra identity)
(defmethod fu3-ra 1 [_] "one")
(defmethod fu3-ra 2 [_] "two")

(defmulti fu3-dflt identity :default :other)
(defmethod fu3-dflt :default [_] :d)

(deftest dispatch-through-the-global-hierarchy
  (is (= :is-shape (fu3-hmm :fu3/sq)))
  (is (= :is-shape (fu3-hmm :fu3/shape))))

(deftest dispatch-through-a-hierarchy-reference-read-at-each-call
  (is (= :parent (fu3-cmm :c)))
  (is (= :d (fu3-cmm :e)))
  (swap! fu3-hh derive :e :p)
  (is (= :parent (fu3-cmm :e))))

(deftest a-custom-default
  (is (= :unknown (fu3-classify {:type :zzz})))
  (is (= :alpha (fu3-classify {:type :a})))
  (is (thrown? IllegalArgumentException (fu3-dflt :zz))))

(deftest preferences-break-ties
  (is (thrown-with-msg? IllegalArgumentException #"neither is preferred" (fu3-pm :fu3/sq2)))
  (prefer-method fu3-pm :fu3/rect :fu3/shape2)
  (is (= :rect (fu3-pm :fu3/sq2)))
  (is (= {:fu3/rect #{:fu3/shape2}} (prefers fu3-pm)))
  (is (thrown? IllegalStateException (prefer-method fu3-pm :fu3/shape2 :fu3/rect)))
  (is (= :rect ((get-method fu3-pm :fu3/sq2) 0)))
  (is (nil? (get-method fu3-pm :fu3/nope))))

(deftest defmulti-is-defonce
  (is (= :hit (fu3-dm :a))))

(deftest remove-all-methods-empties-the-table
  (is (= "one" (fu3-ra 1)))
  (remove-all-methods fu3-ra)
  (is (= 0 (count (methods fu3-ra))))
  (is (thrown? IllegalArgumentException (fu3-ra 1))))

;; a keyword dispatch fn is the keyword invoked on the call's arguments: (emit node ctx) dispatches on (:op node ctx)
(defmulti fu3-kw2 :op)
(defmethod fu3-kw2 :add [node ctx] (+ (:x node) ctx))
(defmethod fu3-kw2 :default [node ctx] [:default ctx])

(deftest keyword-dispatch-takes-every-argument
  (is (= 3 (fu3-kw2 {:op :add :x 1} 2)))
  (is (= [:default 5] (fu3-kw2 {:x 1} 5))))
