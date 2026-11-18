(ns deftype-equals-test
  "A deftype's declared `equals` is consulted by `=` (register #39).

   Contract (Clojure): (= x y) is x.equals(y) for a non-collection
   object; a deftype that declares equals in its Object spec defines
   its value equality with it. The declared method IS registered and
   reachable — (.equals a b), (.toString a) and (hash a) all dispatch
   to the declarations (measured) — but the equality walk (eqv_m in
   program_runtime.vs) never consults it, because the registration
   lives in the interop class registry (core-side data) where the wasm
   equality leg cannot reach it.

   WHAT `=` ANSWERS WITHOUT A DECLARED equals (lane M struct-defect,
   2026-11-16; the operator's ruling of 2026-11-15: \"We have strong
   equality in VS, with merkle hashing everywhere\"): a deftype
   instance is a value — two instances of one type with equal fields
   are `=` (program_runtime.vs $sst_eq; test/vs/struct_value_test.vs
   holds that rule's rows). Before that change eqv_m answered a deftype
   pair by identity alone, and this file's third block pinned it:
   `(is (not= (PlainBox. 1) (PlainBox. 1)))`. That row is now the
   value rule's.

   STATUS: #39 is still open, and this test still FAILS for it. With
   the value rule the first two blocks pass — EqBox's declared equals
   happens to be field equality — so they no longer tell whether the
   declaration was consulted. The block that does is the third: EqKey
   declares an equals that ignores a field, and `=` by fields answers
   the opposite. The fix needs a runtime-visible equals table
   (type-word indexed, the ptab machinery) filled at deftype
   registration and consulted by eqv_m for typed pairs, a dedicated
   substrate change dispositioned in the register entry for #39. It is
   banked here so the change has its regression test ready."
  (:require [clojure.test :refer [deftest testing is]]))

(deftype EqBox [v]
  Object
  (equals [this other] (and (instance? EqBox other) (= v (.-v other))))
  (hashCode [this] (hash v)))

(deftype EqKey [k note]
  Object
  (equals [this other] (and (instance? EqKey other) (= k (.-k other))))
  (hashCode [this] (hash k)))

(deftype PlainBox [v])

(deftest declared-equals-is-consulted
  (testing "two instances the declared equals calls equal are ="
    (is (= (EqBox. 1) (EqBox. 1))))
  (testing "and the ones it calls unequal are not"
    (is (not= (EqBox. 1) (EqBox. 2))))
  (testing "a declared equals that ignores a field decides, not the fields (#39: fails until `=` consults it)"
    (is (= (EqKey. 1 "a") (EqKey. 1 "b")))
    (is (not= (EqKey. 1 "a") (EqKey. 2 "a")))))

(deftest no-declared-equals-is-value-equality
  (testing "a deftype with no declared equals compares by its type and its fields"
    (let [p (PlainBox. 1)]
      (is (= p p))
      (is (= (PlainBox. 1) (PlainBox. 1)))
      (is (not= (PlainBox. 1) (PlainBox. 2))))))
