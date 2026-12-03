;; t5_eqk_test.vs — T5 (3) (2026-12-03): (= x K) / (not= x K) of a boxed local and a small integer literal in test position
;; compares a raw word directly (jit_wasm.vs w5-eqk-box-test?, backend.vs d-eqk-box-test). Every answer is values-equal's.
(ns t5-eqk-test
  (:require [clojure.test :refer [deftest is]]))

(defn is5 [x] (if (= x 5) :yes :no))
(defn is5r [x] (if (= 5 x) :yes :no))
(defn not5 [x] (if (not= x 5) :yes :no))
(defn big [x] (if (= x 65535) :yes :no))
(defn count5 [v] (loop [i 0 n 0] (if (< i (count v)) (recur (inc i) (if (= (nth v i) 5) (inc n) n)) n)))

(deftest raw-words
  (is (= :yes (is5 5)))
  (is (= :no (is5 6)))
  (is (= :no (is5 0)))
  (is (= :no (is5 -5)))
  (is (= :yes (is5r 5)))
  (is (= :no (not5 5)))
  (is (= :yes (not5 4)))
  (is (= :yes (big 65535)))
  (is (= :no (big 65534)))
  (is (= 3 (count5 [5 1 5 2 5]))))

(deftest everything-else-as-values-equal
  (is (= :no (is5 nil)))
  (is (= :no (is5 5.0)))
  (is (= :no (is5 "5")))
  (is (= :no (is5 \5)))
  (is (= :no (is5 :five)))
  (is (= :no (is5 [5])))
  (is (= :yes (is5 (long 5))))
  (is (= :yes (is5 (+ 65530 (- 5 65530)))))
  (is (= :yes (is5 5N)))   ;; Clojure: (= 5N 5) is true (one integer category)
  (is (= :yes (not5 nil)))
  (is (= :yes (not5 5.0)))
  (is (= :no (big 65535.0)))
  (is (= 1 (count5 [5 5.0 nil "5"]))))
