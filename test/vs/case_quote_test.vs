(ns case-quote-test
  (:require [clojure.test :refer [deftest is testing]]))

;; `case` quotes its constants, and `(quote 0)` once analyzed to nil, so `case` never
;; matched 0, and `(quote -1)` / `(quote 70000)` crashed the compiler. A quoted literal is now that literal.

(defn- classify [x]
  (case x
    0 :zero
    -1 :neg
    70000 :big
    (1 2) :small
    :other))

(deftest case-matches-numeric-constants
  (is (= :zero (classify 0)))
  (is (= :neg (classify -1)))
  (is (= :big (classify 70000)))
  (is (= :small (classify 2)))
  (is (= :other (classify 5)))
  (is (= :z (case 0 0x00 :z :no)))
  (is (= :z (case 0 (0) :z :no)))
  (is (= :z (let [n 0] (case n 0 :z :no))))
  (is (= :z (case 0 1 :one 0 :z :no))))

(deftest quote-of-literals
  (is (= 0 (quote 0)))
  (is (= -1 (quote -1)))
  (is (= 70000 '70000))
  (is (= 0.5 '0.5))
  (is (= "s" '"s"))
  (is (= :k ':k))
  (is (= true 'true))
  (is (nil? 'nil))
  (is (= 'x (quote x)))
  (is (= [1 2] '[1 2])))
