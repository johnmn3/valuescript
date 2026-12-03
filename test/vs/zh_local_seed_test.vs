;; zh_local_seed_test.vs — P9 (2026-12-03, GEOMEAN-LEVERS §4.2 / §7): the zh in-place loop takes an accumulator seeded
;; from a LOCAL vector (analyzer.vs zh-init-ok?). The answer is the loop as written; the seed is never written; a seed
;; that is no vector at run time runs the loop as written.
(ns zh-local-seed-test
  (:require [clojure.test :refer [deftest is]]))

(defn bump-all [v]
  (loop [acc v i 0]
    (if (< i (count acc))
      (recur (assoc acc i (* 10 (get acc i))) (inc i))
      acc)))

(defn put-keys [m ks]
  (loop [acc m s ks]
    (if (seq s)
      (recur (assoc acc (first s) true) (rest s))
      acc)))

(deftest local-vector-seed
  (let [v [1 2 3 4 5]
        r (bump-all v)]
    (is (= [10 20 30 40 50] r))
    (is (vector? r))
    (is (= [1 2 3 4 5] v) "the seed is never written")
    (is (= [] (bump-all [])))))

(deftest non-vector-seed-runs-as-written
  (is (= {:a true :b true :z 1} (put-keys {:z 1} [:a :b])))
  (is (= {:a true} (put-keys nil [:a]))))
