;; gaps: RAM-04 · constraints: L11/C13 (the L11 C13 hand-off to L15)
;; vs-test-timeout: 300
;; L15 host-interop · the L11 C13 hand-off (the L11 plan C13; L15 brief)
;; Clojure: `(class (T. 1))` is the class user.T — the object the symbol T names: (= (class (T. 1)) T), and two calls answer
;; the identical Class; (instance? T x), protocol dispatch, inline impls, a record's map->R and its printed form keep
;; working while T's var holds the Class (they read the type's KEY "<ns>/<T>" out of it, never T's value), and a multimethod
;; dispatching on `class` reaches the method defined for T. A defrecord's R is the same kind of object: (= (class (R. 1 2)) R).
;; History: RED on the committed builder (T's var held the key string "hi-type-class-test/T"; L11 R16: [{:vs-type "java.lang.Class" …} false]);
;; the deftype half went green over a member link with the L11 type-object follow-up (vs.core/prog-h-type-object, one interned Class
;; value per qname, analyzer.vs class-value-node, vs.interop/class-of), the record row ((= (class (R. 1 2)) R), last assertion of
;; hi-c13-class-of-an-instance-is-the-type) with the unify-fix-record-class unit (macros.vs expand-deftype-leg-kh* binds a record's name
;; to the type object, vs.interop/class-of admits a record, vs.core/prog-h-type-key reads a type object's key). BUILDER-BOUND: the file
;; moves to vs/test/vs/ when green on the landed builder (the member link carries it today).
(ns hi-type-class-test
  "L15 (L11 C13): a deftype's Class is what its symbol names."
  (:require [clojure.test :refer [deftest is testing]]))

(defprotocol Shape (area [s]))
(deftype Sq [side] Shape (area [s] (* side side)))
(deftype T [a])
(defrecord R [a b])
(extend-type T Shape (area [t] (.-a t)))
(defmulti describe class)
(defmethod describe T [t] [:t (.-a t)])
(defmethod describe :default [x] :other)

(deftest hi-c13-class-of-an-instance-is-the-type
  (is (= (class (T. 1)) T))
  (is (identical? (class (T. 1)) (class (T. 2))))
  (is (= "hi-type-class-test.T" (:name (class (T. 1)))))
  (is (= (class (R. 1 2)) R)))

(deftest hi-c13-the-key-readers-keep-working
  (testing "instance?, an inline impl, extend-type over T"
    (is (instance? T (T. 1)))
    (is (not (instance? T (Sq. 2))))
    (is (= 4 (area (Sq. 2))))
    (is (= 7 (area (T. 7))))
    (is (satisfies? Shape (T. 1))))
  (testing "a record: map->R keeps the keys past the fields, its fields are registered"
    (is (= 3 (:c (map->R {:a 1 :b 2 :c 3}))))
    (is (record? (R. 1 2)))
    (is (= {:a 1 :b 2} (into {} (R. 1 2)))))
  (testing "a multimethod dispatching on class reaches T's method"
    (is (= [:t 5] (describe (T. 5))))
    (is (= :other (describe 1)))))
