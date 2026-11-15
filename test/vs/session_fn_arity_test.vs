(ns session-fn-arity-test
  (:require [clojure.test :refer [deftest is testing]]))

;; model-migration Lane F (D0-32 / D0-36 PACKED): a defn of four or more params is a fn of every arity the language has.
;; THE SESSION once wrote no fn module for one (`#'user/pf4` / `#'user/pf8` a single zero-param def form; arity 9, 12 and a
;; variadic call threw `text=vs…`): 4-8 params ride the closure row's four entries through the packed invoke.d1 ('pak ',
;; program-runtime $calln), past 8 and a variadic tail through rest / applyTo. Defined here, called directly, through a
;; value and through apply — the same file is sent through THE SESSION (`vs/toolchain/fast-loop`'s request seam).

(defn sfa4 [a b c d] [a b c d])
(defn sfa8 [a b c d e f g h] (+ a b c d e f g h))
(defn sfa9 [a b c d e f g h i] [a b c d e f g h i])
(defn sfa12 [a b c d e f g h i j k l] (+ a b c d e f g h i j k l))
(defn sfav [a b & more] [a b (count more) (apply + more)])

(deftest four-params
  (is (= [1 2 3 4] (sfa4 1 2 3 4)))
  (is (= [1 2 3 4] (apply sfa4 [1 2 3 4])) "apply: the packed entry")
  (is (= [5 6 7 8] (let [g sfa4] (g 5 6 7 8))) "through a value"))

(deftest eight-params
  (is (= 36 (sfa8 1 2 3 4 5 6 7 8)))
  (is (= 36 (apply sfa8 (range 1 9))))
  (is (= 8 (let [g sfa8] (g 1 1 1 1 1 1 1 1)))))

(deftest nine-params
  (is (= [1 2 3 4 5 6 7 8 9] (sfa9 1 2 3 4 5 6 7 8 9)))
  (is (= [9 8 7 6 5 4 3 2 1] (apply sfa9 [9 8 7 6 5 4 3 2 1]))))

(deftest twelve-params
  (is (= 78 (sfa12 1 2 3 4 5 6 7 8 9 10 11 12)))
  (is (= 78 (apply sfa12 (range 1 13)))))

(deftest a-variadic-call
  (is (= [1 2 0 0] (sfav 1 2)))
  (is (= [1 2 3 12] (sfav 1 2 3 4 5)))
  (is (= [1 2 7 42] (apply sfav 1 2 [3 4 5 6 7 8 9])))
  (is (= [1 2 1 3] (let [g sfav] (g 1 2 3)))))

;; a redefinition of a four-param fn: the new body answers (Act 0's open trap: its def record threw `text=P`, no row)
(defn sfa4r [a b c d] (* a b c d))
(defn sfa4r [a b c d] (+ a b c d))

(deftest a-redefined-four-param-fn
  (is (= 10 (sfa4r 1 2 3 4)))
  (is (= 10 (apply sfa4r [1 2 3 4]))))
