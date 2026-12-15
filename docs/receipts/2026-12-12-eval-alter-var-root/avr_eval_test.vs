;; vs-test-timeout: 300
(ns ^{:vs/repl true} avr-eval-test
  "After an eval'd alter-var-root, does a read back THROUGH eval see the store? (u4_redef_test, ts/unit-4)
   Weights: 1 store returned, 2 eval reads the root, 4 eval calls the name, 8 eval calls a caller defined in the file,
   16 the file's own deref of the Var, 32 eval's Var is the file's Var (identical?)."
  (:require [clojure.test :refer [deftest is]]))

(defn pure-b [] 1)
(defn caller-b [] (pure-b))

(defn- ok? [f] (try (boolean (f)) (catch Exception e false)))
(defn- weigh [w x] (dotimes [_ w] (is x)))

(deftest read-back-through-eval
  (let [a (ok? #(some? (eval '(alter-var-root #'avr-eval-test/pure-b (constantly (fn [] 2))))))
        b (ok? #(= 2 (eval '((deref #'avr-eval-test/pure-b)))))
        c (ok? #(= 2 (eval '(avr-eval-test/pure-b))))
        d (ok? #(= 2 (eval '(avr-eval-test/caller-b))))
        e (ok? #(= 2 ((deref #'pure-b))))
        f (ok? #(identical? #'pure-b (eval '(var avr-eval-test/pure-b))))]
    (weigh 1 a) (weigh 2 b) (weigh 4 c) (weigh 8 d) (weigh 16 e) (weigh 32 f)))
