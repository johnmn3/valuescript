(ns flips
  "the two flipped deftests of merkle_eq_test.vs (records-and-deftypes) and fin_u5_records_test.vs
   (fu5-deftype-is-no-map), copied form for form: both files wall under `vs test` on this box (a library macro the
   one-shot compile does not load), so their changed rows are run here. A probe, not product code."
  (:require [clojure.test :refer [deftest is testing]]))
(defrecord R [a])
(deftype T [a])
(defrecord Fu5R [a b])
(deftype Fu5T [x])
(deftest records-and-deftypes
  (is (= (->R 1) (->R 1)))
  (is (false? (= (->R 1) {:a 1})))
  (is (false? (= [(->R 1)] [{:a 1}])))
  (is (= [(->R 1)] [(->R 1)]))
  (is (= (T. 1) (T. 1)))
  (is (= [(T. 1)] [(T. 1)]))
  (is (false? (= (T. 1) (T. 2))))
  (is (false? (= [(T. 1)] [(T. 2)])))
  (is (false? (= (T. 1) (->R 1))))
  (is (false? (= [(T. 1)] [{:a 1}]))))
(deftest fu5-deftype-is-no-map
  (let [t (->Fu5T 1)]
    (is (not (map? t)))
    (is (not (record? t)))
    (is (not (coll? t)))
    (is (= 1 (.-x t)))
    (is (= t t))
    ;; a deftype instance is a value (lane M struct-defect, 2026-11-16; the operator's ruling of 2026-11-15: "We have
    ;; strong equality in VS, with merkle hashing everywhere"): equal fields are `=`. This row was
    ;; (is (not= t (->Fu5T 1))), Clojure's Object.equals.
    (is (= t (->Fu5T 1)))
    (is (not= t (->Fu5T 2)))))
