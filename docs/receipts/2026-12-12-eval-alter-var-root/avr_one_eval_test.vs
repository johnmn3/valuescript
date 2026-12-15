;; vs-test-timeout: 300
(ns ^{:vs/repl true} avr-one-eval-test
  "Inside ONE eval form, does alter-var-root store? (u4_redef_test, ts/unit-4)
   Weights: 1 the form's deref of the root after its store, 2 the form's call of the name after its store,
   4 a Var the form interns and reads back in the same form, 8 a later eval reads that interned Var."
  (:require [clojure.test :refer [deftest is]]))

(defn pure-b [] 1)

(defn- ok? [f] (try (boolean (f)) (catch Exception e false)))
(defn- weigh [w x] (dotimes [_ w] (is x)))

(deftest one-eval-form
  (let [a (ok? #(= 2 (eval '(do (alter-var-root #'avr-one-eval-test/pure-b (constantly (fn [] 2)))
                                ((deref #'avr-one-eval-test/pure-b))))))
        b (ok? #(= 2 (eval '(do (alter-var-root #'avr-one-eval-test/pure-b (constantly (fn [] 2)))
                                (avr-one-eval-test/pure-b)))))
        c (ok? #(= 7 (eval '(do (intern 'avr-one-eval-test 'fresh-v 7) (deref #'avr-one-eval-test/fresh-v)))))
        d (ok? #(= 7 (eval '(deref (var avr-one-eval-test/fresh-v)))))]
    (weigh 1 a) (weigh 2 b) (weigh 4 c) (weigh 8 d)))
