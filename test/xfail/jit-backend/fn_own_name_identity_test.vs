;; fn_own_name_identity_test.vs: A CLOSURE'S OWN NAME IS THE CLOSURE. In Clojure the name in (fn go [n] …) is the fn object
;; itself, so it is identical to every other use of the name and to what the fn's maker holds.
;; Here a fn that closes over locals is lifted, its captures ahead of its parameters, and the lifted code holds no closure
;; object: a use of the name as a value mints a new one over the same captures (program_runtime.vs $sc_walk, "a self-ref
;; VALUE"). It calls the same; it is not the same object. And a fn whose whole body is its own name cannot be called at all:
;; the walk rewrites the uses under the body, not a body that is itself the name, and the call stops the program.
;; MEASURED 2026-12-26, release A's pair 0b0cd587efd67929: (fn go [] [k go go]) answers two fns, (identical? a b) false,
;; (= a b) false; ((fn go [] go)) stops the program, `RUN-TRIP … clo-fe54e092c0136163`. A fn that closes over nothing and
;; uses its name anywhere else — passed on, in a vector, in an `if` — calls right.
;; gaps: FN-SELF-1
(ns fn-own-name-identity-test
  (:require [clojure.test :refer [deftest is]]))

(defn uses [k] (fn go [] [k go go]))
(defn plain [] (fn go [] go))

(deftest a-closures-own-name-is-the-closure
  (let [f (uses 1) [_ a b] (f)]
    (is (identical? a b) "two uses in one call")
    (is (identical? f a) "the maker's object")
    (is (= #{f} (conj #{f} a)) "one member of a set")))

;; last: until it is fixed this one stops the program
(deftest a-fn-that-answers-itself
  (let [f (plain)] (is (identical? f (f)))))
