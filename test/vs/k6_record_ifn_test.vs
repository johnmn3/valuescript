(ns k6-record-ifn-test
  "A deftype or defrecord instance implementing clojure.lang.IFn is called at every arity through its invoke, as
   Clojure's: the kernel's apply-value legs 0 … 3 (program-runtime leg_W0 … apply-value-3). MEASURED before (`vs run`
   usermanager-example, run 37, 2026-12-18): its Database record (clojure.lang.IFn (invoke [_] datasource)) called as
   (db) threw \"Wrong number of args (0) passed to a fn\"."
  (:require [clojure.test :refer [deftest is]]))

(defrecord RecFn [v]
  clojure.lang.IFn
  (invoke [_] [:zero v])
  (invoke [_ a] [:one v a])
  (invoke [_ a b] [:two v a b])
  (invoke [_ a b c] [:three v a b c]))

(deftype TypeFn [v]
  clojure.lang.IFn
  (invoke [_] [:zero v])
  (invoke [_ a b c] [:three v a b c]))

(deftest record-ifn-every-arity
  (let [r (->RecFn 7)]
    (is (= [:zero 7] (r)))
    (is (= [:one 7 1] (r 1)))
    (is (= [:two 7 1 2] (r 1 2)))
    (is (= [:three 7 1 2 3] (r 1 2 3)))
    (is (= [:zero 7] (apply r [])))
    (is (= [:three 7 1 2 3] (apply r [1 2 3])))))

(deftest deftype-ifn-zero-and-three
  (let [t (->TypeFn 9)]
    (is (= [:zero 9] (t)))
    (is (= [:three 9 :a :b :c] (t :a :b :c)))))

