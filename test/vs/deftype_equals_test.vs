(ns deftype-equals-test
  "A deftype's declared `equals` is consulted by `=` (register #39).

   Contract (Clojure): (= x y) is x.equals(y) for a non-collection
   object; a deftype that declares equals in its Object spec defines
   its value equality with it. The declared method IS registered and
   reachable — (.equals a b), (.toString a) and (hash a) all dispatch
   to the declarations (measured) — but the equality walk (eqv_m in
   program_runtime.vs) answers a deftype pair by identity alone and
   never consults it, because the registration lives in the interop
   class registry (core-side data) where the wasm equality leg cannot
   reach it.

   STATUS: this test FAILS on the shipped pair and on this branch —
   the fix needs a runtime-visible equals table (type-word indexed,
   the ptab machinery) filled at deftype registration and consulted by
   eqv_m for typed pairs, a dedicated substrate change dispositioned
   in the register entry for #39. It is banked here so the change has
   its regression test ready."
  (:require [clojure.test :refer [deftest testing is]]))

(deftype EqBox [v]
  Object
  (equals [this other] (and (instance? EqBox other) (= v (.-v other))))
  (hashCode [this] (hash v)))

(deftype PlainBox [v])

(deftest declared-equals-is-consulted
  (testing "two instances the declared equals calls equal are ="
    (is (= (EqBox. 1) (EqBox. 1))))
  (testing "and the ones it calls unequal are not"
    (is (not= (EqBox. 1) (EqBox. 2))))
  (testing "a deftype with no declared equals keeps identity equality"
    (let [p (PlainBox. 1)]
      (is (= p p))
      (is (not= (PlainBox. 1) (PlainBox. 1))))))
