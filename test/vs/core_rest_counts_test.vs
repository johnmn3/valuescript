;; core_rest_counts_test.vs — core functions whose last parameter is a rest, called with more than its row of a fixed count
;; takes: the typed array setters over several dimensions and dissoc! over several keys, by a call, through `apply` and
;; held by a local (expected values: Clojure 1.12.0's)
(ns core-rest-counts-test
  (:require [clojure.test :refer [deftest is]]))

(def pick (atom identity))

(deftest typed-setters-over-two-dimensions
  (let [a (make-array Integer/TYPE 2 2)]
    (is (= 5 (aset-int a 0 1 5)))
    (is (= 6 (apply aset-int [a 1 0 6])))
    (is (= 7 (let [f (@pick aset-int)] (f a 1 1 7))))
    (is (= [[0 5] [6 7]] (mapv vec a))))
  (let [a (make-array Long/TYPE 2 2)] (is (= [5 5] [(aset-long a 1 1 5) (aget a 1 1)])))
  (let [a (make-array Short/TYPE 2 2)] (is (= [5 5] [(aset-short a 1 1 5) (long (aget a 1 1))])))
  (let [a (make-array Byte/TYPE 2 2)] (is (= [5 5] [(aset-byte a 1 1 5) (long (aget a 1 1))])))
  (let [a (make-array Float/TYPE 2 2)] (is (= [1.5 1.5] [(aset-float a 1 1 1.5) (double (aget a 1 1))])))
  (let [a (make-array Double/TYPE 2 2)] (is (= [1.5 1.5] [(aset-double a 1 1 1.5) (aget a 1 1)])))
  (let [a (make-array Character/TYPE 2 2)] (is (= [\q \q] [(aset-char a 1 1 \q) (aget a 1 1)])))
  (let [a (make-array Boolean/TYPE 2 2)] (is (= [true true] [(aset-boolean a 1 1 true) (aget a 1 1)]))))

(deftest typed-setters-over-three-dimensions
  (let [a (make-array Integer/TYPE 2 2 2)]
    (is (= 9 (aset-int a 1 0 1 9)))
    (is (= [[[0 0] [0 0]] [[0 9] [0 0]]] (mapv (fn [x] (mapv vec x)) a)))))

(deftest dissoc-of-several-keys
  (let [t (fn [] (transient {1 :a 2 :b 3 :c 4 :d}))]
    (is (= {3 :c 4 :d} (persistent! (dissoc! (t) 1 2))))
    (is (= {4 :d} (persistent! (dissoc! (t) 1 2 3))))
    (is (= {4 :d} (persistent! (apply dissoc! (t) [1 2 3]))))
    (is (= {4 :d} (persistent! (let [f (@pick dissoc!)] (f (t) 1 2 3)))))
    (is (= {2 :b 3 :c 4 :d} (persistent! (dissoc! (t) 1))))))

(defn wrong "the count the arity error t throws names, else what t answers" [t]
  (try (t)
       (catch clojure.lang.ArityException e (parse-long (second (re-find #"^Wrong number of args \((\d+)\)" (ex-message e)))))))

(deftest too-few-stay-refused
  (is (= 2 (wrong (fn [] (apply aset-int [(int-array 2) 1])))))
  (is (= 2 (wrong (fn [] ((@pick aset-boolean) (boolean-array 2) 1)))))
  (is (= 1 (wrong (fn [] (apply dissoc! [(transient {})]))))))
