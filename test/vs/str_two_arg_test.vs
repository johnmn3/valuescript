(ns str-two-arg-test
  (:require [clojure.test :refer [deftest is testing]]))

;; D9-52 / D9-56 pin: 2-arg `str` (program-runtime $st, the u.f2 "str" row) renders each operand as 1-arg `str`
;; does ($st1). MEASURED before (dev image of build16, session probe): `(str [1] 5)`, `(str 5 [1])` and
;; `(str (vector 1) 5)` each trapped (`unreachable`) in $st, while `(str [1])` answered "[1]" — the D9-48 multi-arity
;; fast-loop case `(str (fl-mm 1) (fl-mm 1 2 3))` died on this, not on its arms.

(defn- two-arity
  ([a] [:one a])
  ([a b c] [:three a b c]))

(deftest str-vector-operand
  (testing "a vector beside a number, either side"
    (is (= "[1]5" (str [1] 5)))
    (is (= "5[1]" (str 5 [1])))
    (is (= "[1]5" (str (vector 1) 5))))
  (testing "two collections"
    (is (= "[1][2]" (str [1] [2])))
    (is (= "{:a 1}x" (str {:a 1} "x"))))
  (testing "nil beside a collection"
    (is (= "[1]" (str nil [1])))
    (is (= "[1]" (str [1] nil))))
  (testing "a multi-arity fn's arms, both in one form"
    (is (= "[:one 1][:three 1 2 3]" (str (two-arity 1) (two-arity 1 2 3))))))
