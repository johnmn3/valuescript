;; gaps: RAM-04 · constraints: L11/C13
(ns deftype-type-object-test
  "RAM-04, C13 — `T` of a deftype names its TYPE OBJECT, the one interned
   Class value `(class (T. 1))` answers, so the consumers of a deftype's name and of a Class value agree on it: `instance?`,
   `extend-type`, `extend` / `extends?`, a multimethod dispatching on `class`, a runtime class value reaching `instance?`,
   `bases` / `supers` / `cast` / `class?` of `(class inst)`.

   The L11-c13 take's test (the other team's producer, landed on the unified tree): fixed_layout_deftype_test.vs pins the
   `(= (class (T. 1)) T)` core of C13 but walls on C11's trap before it runs, so this file carries the type object's
   consumers on their own. Measured on the committed builder with the take's interop.vs in front: WALLED
   `vs.core/prog-h-type-object` (no producer); over a member link of core.vs + macros.vs from the pre-fix cherry-pick the
   `class?*` family answered false / nil / ClassCastException for the object (a typed kind-2 value no `map?` admits).

   Defines no fixed-layout type on purpose: in a namespace that does, vs.interop/class-name-of answers java.lang.Object for a
   map-representation instance (measured identically BEFORE this take, on the base tree and the committed builder), so
   `instance?` of a Class value and `cast` read that wrong name — the take's report named it OPEN; the L11 type-object follow-up
   closed it (class_name_of_fixed_layout_test.vs) and made the object the plain Class map every Class value is, equal and identical to
   the dotted class literal (deftype_class_literal_test.vs); the struct representation's C13 is deftype_type_object_struct_test.vs."
  (:require [clojure.test :refer [deftest is]]))

(deftype T [a])
(deftype T9 [a])
(defrecord R [a])
(defprotocol P (hi [this]))
(extend-type T P (hi [this] :t))
(extend-type R P (hi [this] :r))
(defprotocol Q (qq [this]))
(extend T9 Q {:qq (fn [this] :q-t9)})
(defmulti dispatch class)
(defmethod dispatch T [_] :t)
(defmethod dispatch T9 [_] :t9)

(deftest class-of-an-instance-is-the-type
  (is (= (class (T. 1)) T))
  (is (identical? (class (T. 1)) (class (T. 2))))
  (is (not= (class (T. 1)) (class (T9. 1)))))

(deftest instance-of-the-type
  (is (instance? T (T. 1)))
  (is (not (instance? T (T9. 1))))
  (is (instance? R (->R 1)))
  (is (instance? (class (T. 1)) (T. 1)))
  (is (not (instance? (class (T. 1)) (T9. 1)))))

;; a class VALUE reaching instance? at run time (a local, a fn argument): vs.interop/instance-of?, class?*
(deftest instance-of-a-runtime-class-value
  (let [c T] (is (instance? c (T. 1))) (is (not (instance? c (T9. 1)))))
  (is (= [true false] (map (fn [k] (instance? k (T. 1))) [T T9]))))

(deftest class-value-consumers-read-the-type-object
  (is (class? (class (T. 1))))
  (is (some? (bases (class (T. 1)))))
  (is (some? (supers (class (T. 1)))))
  (is (some? (cast (class (T. 1)) (T. 1))))
  (is (= "deftype-type-object-test.T" (.getName (class (T. 1)))))
  (is (= "deftype-type-object-test.T" (:name (class (T. 1))))))

(deftest the-type-object-keys-collections
  (is (= :found (get {T :found} (class (T. 1)))))
  (is (= 2 (count (set [(class (T. 1)) (class (T. 2)) (class (T9. 1))]))))
  (is (some? (some #{T} [(class (T. 1))]))))

(deftest protocol-consumers-of-the-name
  (is (= :t (hi (T. 1))))
  (is (= :r (hi (->R 1))))
  (is (= :q-t9 (qq (T9. 1))))
  (is (extends? P T))
  (is (not (extends? P T9)))
  (is (extends? Q T9))
  (is (thrown? Throwable (hi (T9. 1)))))

(deftest multimethod-dispatching-on-class
  (is (= :t (dispatch (T. 1))))
  (is (= :t9 (dispatch (T9. 1)))))
