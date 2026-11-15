(ns l07-c14-realized-test
  "L07 C14 -- (realized? (atom x)) throws ClassCastException, as for a ref, an agent or any non-IPending value; a
   delay, a promise, a future and a lazy seq keep their answers.

   VSv1 runtime.js:4938-4967@1b37d45e (`realized?` matches VFuture, promise, delay, LazySeq, Cons and throws
   TypeError(\"realized?: only valid on promise/delay/future/lazy-seq\") for anything else); Clojure's IPending
   cast (ClassCastException).
   Plan: the L07 plan C14 (gap ATOM-09)."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- cce [f]
  (try (do (f) :answered) (catch :default e (:name (type e)))))

(deftest realized?-refuses-an-atom
  (is (= "java.lang.ClassCastException" (cce (fn [] (realized? (atom 1))))))
  (is (= "java.lang.ClassCastException" (cce (fn [] (realized? (ref 1))))))
  (is (= "java.lang.ClassCastException" (cce (fn [] (realized? (agent 1)))))))

(deftest realized?-still-answers-delay-promise-future-lazy-seq
  (let [d (delay 1)
        r0 (realized? d)
        _ (force d)
        r1 (realized? d)]
    (is (= [false false true false true]
           [r0 (realized? (promise)) r1 (realized? (map inc [1])) (realized? (future 1))]))))
