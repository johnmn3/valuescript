;; vs-test-timeout: 300
(ns ^{:vs/repl true} avr-repl-test
  "Does an alter-var-root reach an already-compiled call of a name defined once? (u4_redef_test, ts/unit-4)
   Each check is asserted 2^k times, so the passed count read in binary names the checks that hold:
   1 eval returned, 2 root moved (eval), 4 direct call (eval), 8 caller (eval),
   16 root moved (same unit), 32 direct call (same unit), 64 caller (same unit), 128 store returned (same unit)."
  (:require [clojure.test :refer [deftest is]]))

(defn pure-b [] 1)
(defn caller-b [] (pure-b))
(defn pure-e [] 1)
(defn caller-e [] (pure-e))

(defn- ok? [f] (try (boolean (f)) (catch Exception e false)))
(defn- weigh [w x] (dotimes [_ w] (is x)))

(deftest eval-unit-store
  (let [a (ok? #(some? (eval '(alter-var-root #'avr-repl-test/pure-b (constantly (fn [] 2))))))
        b (ok? #(= 2 ((deref #'pure-b))))
        c (ok? #(= 2 (pure-b)))
        d (ok? #(= 2 (caller-b)))]
    (weigh 1 a) (weigh 2 b) (weigh 4 c) (weigh 8 d)))

(deftest same-unit-store
  (let [a (ok? #(do (alter-var-root #'pure-e (constantly (fn [] 2))) true))
        b (ok? #(= 2 ((deref #'pure-e))))
        c (ok? #(= 2 (pure-e)))
        d (ok? #(= 2 (caller-e)))]
    (weigh 128 a)
    (weigh 16 b) (weigh 32 c) (weigh 64 d)))
