;; gaps: RAM-04 · constraints: L11/C13
(ns dcl
  "RAM-04, C13 follow-up (C13; the ruling
   of 2026-10-14 11:51 PM ET) -- `T` of a deftype, `(class (T. 1))` and
   the dotted class literal `dcl.T` are ONE value, as on the JVM: `(= (class (T. 1)) dcl.T)` and `(identical? (class (T. 1)) dcl.T)` are
   true, for a map-representation and a fixed-layout (`^:int32`) deftype alike, and everything that reads a Class value (a map key, a set
   member, `instance?`, `cast`, `bases`, `supers`, `type`, `class?`, the printer) reads the same one.

   EVERY assertion is JVM-measured: this file, loaded as it stands by `java -cp clojure-1.12.0.jar clojure.main`, runs 35 assertions in 5
   tests, 0 failures, 0 errors (the receipt is in the commit body of the unit that added it). The namespace is `dcl` (no hyphen) so
   that the dotted literal reads on the JVM (`dcl.T`) and here (a hyphenated namespace's class is `a-b.T` here and `a_b.T` there).
   `T20` names its field `b`, not `a`: a field name that another deftype of the file marks `^:int32` takes that mark here too (the
   reader's symbol metadata is one table keyed by the symbol's text; class_name_of_fixed_layout_test.vs is the receipt)."
  (:require [clojure.test :refer [deftest is]]))

(deftype T [a])
(deftype T9 [a])
(deftype T20 [^:int32 b])
(defprotocol P (hi [this]))
(extend-type T P (hi [this] :t))

;; the core of the ruling: the dotted Class literal and the instance's class are one value
(deftest the-dotted-literal-is-the-class-of-an-instance
  (is (= (class (T. 1)) dcl.T))
  (is (identical? (class (T. 1)) dcl.T))
  (is (= dcl.T (class (T. 2))))
  (is (= (class (T. 1)) T))
  (is (identical? (class (T. 1)) T))
  (is (identical? T dcl.T))
  (is (= (type (T. 1)) dcl.T))
  (is (identical? (type (T. 1)) dcl.T))
  (is (not= (class (T. 1)) dcl.T9))
  (is (not (identical? (class (T. 1)) dcl.T9)))
  (is (not= (class (T. 1)) (class (T9. 1)))))

;; the fixed-layout (struct) representation: the same value
(deftest the-dotted-literal-is-the-class-of-a-fixed-layout-instance
  (is (= (class (T20. 1)) dcl.T20))
  (is (identical? (class (T20. 1)) dcl.T20))
  (is (identical? (class (T20. 1)) T20))
  (is (not= (class (T20. 1)) dcl.T)))

;; the Class value as a key, a member, a hash
(deftest the-class-literal-keys-collections
  (is (= :found (get {dcl.T :found} (class (T. 1)))))
  (is (= :found (get {(class (T. 1)) :found} dcl.T)))
  (is (contains? #{dcl.T} (class (T. 1))))
  (is (= 2 (count (set [(class (T. 1)) dcl.T (class (T9. 1))]))))
  (is (= (hash (class (T. 1))) (hash dcl.T)))
  (is (some? (some #{dcl.T} [(class (T. 1))]))))

;; what read the Class value before keeps answering (instance? / cast / bases / supers / class?), through the literal too
(deftest class-value-consumers-read-the-one-value
  (is (instance? (class (T. 1)) (T. 1)))
  (is (not (instance? (class (T. 1)) (T9. 1))))
  (is (instance? dcl.T (T. 1)))
  (is (class? (class (T. 1))))
  (is (class? dcl.T))
  (is (some? (bases dcl.T)))
  (is (some? (supers dcl.T)))
  (let [x (T. 1)] (is (identical? x (cast dcl.T x))))
  (is (thrown? ClassCastException (cast dcl.T (T9. 1)))))

;; the name and the printed form
(deftest the-name-and-the-printed-form
  (is (= "dcl.T" (.getName (class (T. 1)))))
  (is (= "dcl.T" (.getName dcl.T)))
  (is (= "dcl.T" (pr-str (class (T. 1)))))
  (is (= "dcl.T" (pr-str dcl.T)))
  (is (= :t (hi (T. 1)))))
