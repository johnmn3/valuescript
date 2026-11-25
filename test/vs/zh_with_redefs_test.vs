;; Regression test for ZH var-redefinition guard (with-redefs / with-redefs-fn
;; after a reduce / reduce-kv / loop / hoisted fn-builder site is compiled).
(ns zh-with-redefs-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn add-kv [m [k v]]
  (assoc m k (+ (get m k 0) v)))

(defn sum-pairs [pairs]
  (reduce add-kv {} pairs))

(defn kv-step [m k v]
  (assoc m k (+ (get m k 0) v)))

(defn sum-kv [m]
  (reduce-kv kv-step {} m))

(defn inner-add [m k]
  (assoc m k (+ (get m k 0) 1)))

(defn outer-batch [m ks]
  (reduce inner-add m ks))

(defn sum-batches [batches]
  (reduce outer-batch {} batches))

(defn loop-batches [batches]
  (loop [i 0 acc {}]
    (if (< i (count batches))
      (recur (inc i) (reduce inner-add acc (nth batches i)))
      acc)))

(defn count-keys-hoist [ks]
  (reduce (fn [m k] (update m k (fnil inc 0))) {} ks))

(deftest zh-respects-later-with-redefs
  (testing "unit defn step compiled before with-redefs observes the redefinition"
    (is (= {:a 3 :b 5} (sum-pairs [[:a 1] [:b 5] [:a 2]])))
    (is (= {}
           (with-redefs [add-kv (fn [m _] m)]
             (sum-pairs [[:a 1] [:b 5] [:a 2]]))))
    (is (= {:a 3 :b 5} (sum-pairs [[:a 1] [:b 5] [:a 2]]))))

  (testing "reduce-kv unit defn step observes later with-redefs"
    (is (= {:a 10 :b 20} (sum-kv {:a 10 :b 20})))
    (is (= {}
           (with-redefs [kv-step (fn [m _ _] m)]
             (sum-kv {:a 10 :b 20})))))

  (testing "with-redefs-fn observes later redefinition"
    (is (= {:only 1}
           (with-redefs-fn {#'add-kv (fn [_ _] {:only 1})}
             (fn [] (sum-pairs [[:a 1] [:b 2]]))))))

  (testing "nested reduce step (outer -> inner) observes redef of either var"
    (is (= {:x 2 :y 1} (sum-batches [[:x :y] [:x]])))
    (is (= {}
           (with-redefs [inner-add (fn [m _] m)]
             (sum-batches [[:x :y] [:x]]))))
    (is (= {:x 10}
           (with-redefs [outer-batch (fn [_ _] {:x 10})]
             (sum-batches [[:x :y] [:x]])))))

  (testing "loop accumulator with nested reduce observes later with-redefs"
    (is (= {:x 2 :y 1} (loop-batches [[:x :y] [:x]])))
    (is (= {}
           (with-redefs [inner-add (fn [m _] m)]
             (loop-batches [[:x :y] [:x]])))))

  (testing "hoisted core fn builder matches the unfused form under with-redefs"
    (is (= {:a 2 :b 1} (count-keys-hoist [:a :a :b])))
    (is (= (with-redefs [inc (fn [x] (+ x 10))]
             #_{:clj-kondo/ignore [:unresolved-symbol]} (no-fuse (reduce (fn [m k] (update m k (fnil inc 0))) {} [:a :a :b])))
           (with-redefs [inc (fn [x] (+ x 10))]
             (count-keys-hoist [:a :a :b]))))
    (is (= {:a 2 :b 1} (count-keys-hoist [:a :a :b])))))
