;; t8_def_read_test.vs — T8's read without a hold (2026-12-03, GEOMEAN-LEVERS §4.1 T8; John's ruling 2026-12-02: a redefined
;; def's old value is permanent). A def's value is read by the identity cache with no pin and no keep (vars.vs vr-cached);
;; every root a commit replaces is made permanent (vars.vs vr_commit_root). Every answer is Clojure's: a read sees the
;; latest root, and a value read before a redefinition stays whole after it, through allocation and redefinition churn.
(ns t8-def-read-test
  (:require [clojure.test :refer [deftest is]]))

(def tv [1 2 3])
(def tm {:a 1 :b [10 20]})

(defn read-loop [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count tv))) acc)))
(defn churn [n] (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc (vec (range 8)))) (count acc))))

(deftest a-def-read-in-a-loop-sees-its-root
  (is (= 3000 (read-loop 1000)))
  (def tv [1 2])
  (is (= 2000 (read-loop 1000))))

(deftest a-value-read-before-a-redefinition-stays-whole
  (let [old tm]
    (loop [i 0] (when (< i 200) (def tm {:a i :b [i (inc i)]}) (recur (inc i))))
    (is (= 64 (churn 64)))
    (is (= {:a 1 :b [10 20]} old))
    (is (= {:a 199 :b [199 200]} tm))))

(def counter 0)
(deftest alter-var-root-in-a-loop-reads-each-root
  (is (= 4950 (loop [i 0 acc 0] (if (< i 100) (do (alter-var-root #'counter (constantly i)) (recur (inc i) (+ acc counter))) acc))))
  (is (= 99 counter)))
