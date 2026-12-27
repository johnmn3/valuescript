(ns k6-reify-reduce-test
  "reduce over a coll that implements clojure.lang.IReduceInit / IReduce — a reify or a deftype — calls the coll's own
   reduce, as clojure.core/reduce sends it to (.reduce coll f init). MEASURED before (2026-12-18, pair probe42):
   ring.util.codec/form-decode's (reduce f {} (reify IReduceInit …)) answered the reify's own entries,
   {[:vs-type \"ring.util.codec/reify__1\"] \"\", [:vs-reify {\"reduce\" fn}] \"\"}, and usermanager's POST /user/save
   threw \"class clojure.lang.MapEntry cannot be cast to class clojure.lang.Named\"."
  (:require [clojure.test :refer [deftest is]]))

(defn ri [xs]
  (reify clojure.lang.IReduceInit
    (reduce [_ f init] (loop [acc init s (seq xs)]
                         (if s (let [r (f acc (first s))] (if (reduced? r) @r (recur r (next s)))) acc)))))

(deftype R2 [xs]
  clojure.lang.IReduce
  (reduce [_ f] (reduce f xs))
  clojure.lang.IReduceInit
  (reduce [_ f init] (reduce f init xs)))

(deftest reify-ireduceinit
  (is (= 6 (reduce + 0 (ri [1 2 3]))))
  (is (= {"a" "1" "b" "2"} (reduce (fn [m [k v]] (assoc m k v)) {} (ri [["a" "1"] ["b" "2"]]))))
  (is (= 3 (reduce (fn [a x] (if (= x 3) (reduced x) (+ a x))) 0 (ri [1 2 3 4])))))

(deftest deftype-ireduce
  (is (= 10 (reduce + (R2. [1 2 3 4]))))
  (is (= 20 (reduce + 10 (R2. [1 2 3 4])))))

(deftest plain-colls-unchanged
  (is (= 6 (reduce + [1 2 3])))
  (is (= 6 (reduce + 0 '(1 2 3))))
  (is (= [:a :b] (reduce (fn [a [k _]] (conj a k)) [] (sorted-map :a 1 :b 2))))
  (is (= 2 (count (reduce conj [] {:a 1 :b 2})))))
