(ns l07-c9-validator-every-attempt-test
  "L07 C9 -- the validator runs on every attempt's candidate before that attempt's CAS, and a rejecting validator
   throws IllegalStateException and leaves the atom unchanged on every entry (swap!, reset!, compare-and-set!,
   swap-vals!, reset-vals!).

   VSv1 core.js:3962-3966@1b37d45e (validate inside the retry loop, before atomCAS); runtime.js:2153-2155,
   2165-2167, 2179-2181 (every heap write validates first: 'Validator rejected reference state'); Clojure
   ARef.validate before every set/CAS.
   Plan: the L07 plan C9 (gap ATOM-01)."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest the-validator-sees-every-attempts-candidate
  (testing "the install's 0, then the lost attempt's 999 and 1, then the retry's 999 and 1000"
    (let [a (atom 0)
          calls (atom [])]
      (set-validator! a (fn [v] (swap! calls conj v) true))
      (swap! a (fn [old] (do (reset! a 999) (inc old))))
      (is (= [1000 [0 999 1 999 1000]] [@a @calls])))))

(defn- thrown [f]
  (try (do (f) :returned) (catch :default e (:name (type e)))))

(deftest a-rejecting-validator-leaves-the-atom-unchanged
  (let [a (atom 0)]
    (set-validator! a even?)
    (testing "swap!"
      (is (= "java.lang.IllegalStateException" (thrown (fn [] (swap! a inc)))))
      (is (= 0 @a)))
    (testing "reset!"
      (is (= "java.lang.IllegalStateException" (thrown (fn [] (reset! a 1)))))
      (is (= 0 @a)))
    (testing "compare-and-set!"
      (is (= "java.lang.IllegalStateException" (thrown (fn [] (compare-and-set! a 0 1)))))
      (is (= 0 @a)))
    (testing "swap-vals!"
      (is (= "java.lang.IllegalStateException" (thrown (fn [] (swap-vals! a inc)))))
      (is (= 0 @a)))
    (testing "reset-vals!"
      (is (= "java.lang.IllegalStateException" (thrown (fn [] (reset-vals! a 1)))))
      (is (= 0 @a)))
    (testing "an accepted write still lands"
      (is (= 2 (swap! a + 2)))
      (is (= 2 @a)))))
