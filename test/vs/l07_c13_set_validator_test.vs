(ns l07-c13-set-validator-test
  "L07 C13 -- `set-validator!` with a validator the atom's current value fails throws IllegalStateException and
   installs nothing: the atom's value and get-validator are unchanged; nil uninstalls; a non-fn validator throws
   ClassCastException.

   VSv1 runtime.js:4753-4765@1b37d45e (`if (vfn && !vfn(V.deref(a))) throw new Error('Validator rejected reference
   state')` before `a._validator = vfn`; a non-function -> TypeError); Clojure ARef.setValidator (`validate(vf,
   state)` then install).
   Plan: the L07 plan C13 (gap ATOM-04)."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest set-validator!-refuses-a-validator-the-current-value-fails
  (let [a (atom -1)]
    (is (= [:rejected "java.lang.IllegalStateException" nil -1]
           (try (do (set-validator! a pos?) [:accepted (fn? (get-validator a)) @a])
                (catch :default e [:rejected (:name (type e)) (get-validator a) @a]))))
    (testing "nothing was installed: a write the refused validator would reject lands"
      (is (= -2 (try (swap! a dec) (catch :default e :rejected)))))))

(deftest set-validator!-nil-uninstalls
  (let [a (atom 5)]
    (set-validator! a pos?)
    (set-validator! a nil)
    (reset! a -5)
    (is (= [nil -5] [(get-validator a) @a]))))

(deftest set-validator!-non-fn-throws-class-cast
  (is (= [:rejected "java.lang.ClassCastException"]
         (try (do (set-validator! (atom 1) 5) [:accepted])
              (catch :default e [:rejected (:name (type e))])))))
