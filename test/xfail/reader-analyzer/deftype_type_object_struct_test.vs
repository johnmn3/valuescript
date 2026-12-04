;; gaps: RAM-04 · constraints: L11/C13
(ns deftype-type-object-struct-test
  "RAM-04, C13, the fixed-layout (struct) representation — `T20` of a
   deftype whose every field carries a layout hint names the same kind of type object a map-representation deftype does, and
   `(class (T20. 1))` is it. The L11-c13 take's struct deftest (the other team's class-of-a-struct-instance-is-the-type of
   fixed_layout_deftype_test.vs), run on its own: that file walls on C11's int32 trap (`(T20. 2147483648)`, rc 134) before any C13 deftest
   runs, so the struct representation's C13 has no other runnable receipt.

   Measured on the committed builder with the take's interop.vs in front: WALLED `vs.core/prog-h-type-object` (no producer)."
  (:require [clojure.test :refer [deftest is]]))

(deftype T20 [^:int32 a])
(deftype T [a])

(deftest class-of-a-struct-instance-is-the-type
  (is (= (class (T20. 1)) T20))
  (is (identical? (class (T20. 1)) (class (T20. 2))))
  (is (instance? T20 (T20. 1)))
  (is (not (instance? T20 (T. 1)))))
