;; with_redefs_caller_test.vs — a redefinition must reach a caller compiled before it, as on the JVM (with-redefs swaps
;; the Var's root; a caller reads the Var). MEASURED red on the shipped pair 2026-10-31 at every arity (1, 3, 4, 9, 12,
;; variadic): the caller keeps the old body — a plain program's cross-form calls are THE LINK's `:direct` binding, which
;; reads no Var. Under THE SESSION's `:redef` dev image a loaded caller DOES see a redefinition at arity <= 3 (model-
;; migration D0-32, probe 2's r3 row). This file is the pin of the plain-program half; it is not to be weakened.
;;
;; Run: vs test with_redefs_caller
(ns with-redefs-caller-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn r1 [a] [a])
(defn r3 [a b c] [a b c])
(defn r4 [a b c d] [a b c d])
(defn r9 [a b c d e f g h i] [a b c d e f g h i])
(defn r12 [a b c d e f g h i j k l] [a b c d e f g h i j k l])
(defn rr [a & r] [a r])

(defn call-r1 [x] (r1 x))
(defn call-r3 [x] (r3 x 2 3))
(defn call-r4 [x] (r4 x 2 3 4))
(defn call-r9 [x] (r9 x 2 3 4 5 6 7 8 9))
(defn call-r12 [x] (r12 x 2 3 4 5 6 7 8 9 10 11 12))
(defn call-rr [x] (rr x 2 3))

(deftest a-redefinition-reaches-the-caller
  (with-redefs [r1 (fn [a] [a :new])
                r3 (fn [a b c] [c b a])
                r4 (fn [a b c d] [d c b a])
                r9 (fn [a b c d e f g h i] [i h g f e d c b a])
                r12 (fn [a b c d e f g h i j k l] [l k j i h g f e d c b a])
                rr (fn [a & r] [(vec r) a])]
    (is (= [1 :new] (call-r1 1)))
    (is (= [3 2 1] (call-r3 1)))
    (is (= [4 3 2 1] (call-r4 1)))
    (is (= [9 8 7 6 5 4 3 2 1] (call-r9 1)))
    (is (= [12 11 10 9 8 7 6 5 4 3 2 1] (call-r12 1)))
    (is (= [[2 3] 1] (call-rr 1)))))
