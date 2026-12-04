;; gaps: RAM-04 · constraints: L11/C13
(ns rcl
  "RAM-04, C13 (C13) for a RECORD -- `R` of a defrecord, `(class (R. 1 2))`,
   `(class (->R 1 2))`, `(class (map->R {...}))` and the dotted class literal `rcl.R` are ONE value, as on the JVM:
   `(= (class (R. 1 2)) R)` and `(identical? (class (R. 1 2)) R)` are true, as for a deftype's `T`
   (deftype_class_literal_test.vs). Everything that reads a record's Class (a map key, a set member, `instance?`, `type`, a multimethod
   dispatching on `class`, protocol dispatch, `extend-type`, `satisfies?`) reads the same one.

   EVERY assertion but the last test's is JVM-measured: this file with that one test cut, loaded by
   `java -cp clojure-1.12.0.jar clojure.main`, runs with 0 failures and 0 errors (the receipt is in the commit body of the unit that
   added it). The last test, `the-vs-class-name-contract`, is the VS contract L15's hi_type_class_test.vs asserts for a deftype
   (`(:name (class x))` is the class name here; nil on the JVM). The namespace is `rcl` (no hyphen) so that the dotted literal reads on
   the JVM (`rcl.R`) and here. `Cons` is a record named like a built-in class: its Class, `instance?` and protocol impls must stay the
   record's own, not the built-in seq's."
  (:require [clojure.test :refer [deftest is]]))

(defrecord R [a b])
(defrecord R2 [a b])
(defrecord Cons [a])
(defprotocol Shape (area [s]))
(extend-type R Shape (area [r] (+ (:a r) (:b r))))
(extend-type Cons Shape (area [r] (:a r)))
(defmulti describe class)
(defmethod describe R [r] [:r (:a r)])
(defmethod describe :default [x] :other)

;; the core: the record's name, its constructors' class and the dotted literal are one value
(deftest the-record-name-is-the-class-of-its-instances
  (is (= (class (R. 1 2)) R))
  (is (= (class (->R 1 2)) R))
  (is (= (class (map->R {:a 1 :b 2})) R))
  (is (identical? (class (R. 1 2)) R))
  (is (identical? (class (->R 1 2)) R))
  (is (identical? (class (map->R {:a 1})) R))
  (is (identical? (class (R. 1 2)) (class (R. 3 4))))
  (is (= R (class (R. 2 3))))
  (is (= (class (R. 1 2)) rcl.R))
  (is (identical? (class (R. 1 2)) rcl.R))
  (is (identical? R rcl.R))
  (is (= (type (R. 1 2)) R))
  (is (identical? (type (R. 1 2)) R)))

;; a record is its own class and no other record's
(deftest a-record-class-is-the-records-own
  (is (not= (class (R. 1 2)) R2))
  (is (not (identical? (class (R. 1 2)) R2)))
  (is (not= (class (R. 1 2)) (class (R2. 1 2))))
  (is (not= (class (R. 1 2)) (class {:a 1 :b 2})))
  (is (not= (class (R. 1 2)) Cons)))

;; what is done to a record keeps or drops the class as on the JVM: assoc keeps it, dissoc of a declared field leaves a plain map
(deftest operations-on-a-record-and-its-class
  (is (= (class (assoc (R. 1 2) :c 3)) R))
  (is (identical? (class (assoc (R. 1 2) :c 3)) R))
  (is (= (class (map->R {:a 1 :b 2 :c 3})) R))
  (is (= 3 (:c (map->R {:a 1 :b 2 :c 3}))))
  (is (not= (class (dissoc (R. 1 2) :a)) R))
  (is (= (class (dissoc (R. 1 2) :c)) R)))

;; a Class value as a map key and as a set member: the record's own object
(deftest the-record-class-as-a-value
  (is (= 1 (get {R 1} (class (R. 1 2)))))
  (is (contains? #{R} (class (R. 5 6))))
  (is (not (contains? #{R2} (class (R. 5 6)))))
  (is (= 2 (count (conj #{R} (class (R2. 1 2))))))
  (is (= 1 (count (conj #{R} (class (R. 1 2)))))))

;; the readers that took the record's key string keep answering: instance?, protocol impls, satisfies?, a multimethod on class
(deftest the-record-readers-keep-working
  (is (instance? R (R. 1 2)))
  (is (not (instance? R (R2. 1 2))))
  (is (not (instance? R {:a 1 :b 2})))
  (is (record? (R. 1 2)))
  (is (satisfies? Shape (R. 1 2)))
  (is (not (satisfies? Shape (R2. 1 2))))
  (is (= 3 (area (R. 1 2))))
  (is (= [:r 1] (describe (R. 1 2))))
  (is (= [:r 1] (describe (map->R {:a 1}))))
  (is (= :other (describe (R2. 1 2))))
  (is (= :other (describe 1)))
  (is (= {:a 1 :b 2} (into {} (R. 1 2))))
  (is (= "#rcl.R{:a 1, :b 2}" (pr-str (R. 1 2)))))

;; a record named like a built-in class (Cons) keeps its own class, key and impls
(deftest a-record-named-like-a-builtin
  (is (= (class (Cons. 1)) Cons))
  (is (identical? (class (Cons. 1)) Cons))
  (is (instance? Cons (Cons. 1)))
  (is (not (instance? Cons (list 1))))
  (is (not (instance? Cons [1])))
  (is (satisfies? Shape (Cons. 1)))
  (is (= 5 (area (Cons. 5)))))

;; VS-only (nil on the JVM): a Class value is a map here and its :name is the qualified class name, as L15's hi_type_class_test.vs
;; asserts for a deftype
(deftest the-vs-class-name-contract
  (is (= "rcl.R" (:name (class (R. 1 2)))))
  (is (= "rcl.R" (:name R)))
  (is (= "rcl.Cons" (:name (class (Cons. 1))))))
