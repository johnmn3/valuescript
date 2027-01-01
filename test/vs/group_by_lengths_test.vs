(ns group-by-lengths-test (:require [clojure.test :refer [deftest is]]))
(defn model [f xs] (loop [m {} [x & r :as s] (seq xs)] (if s (recur (assoc m (f x) (conj (get m (f x) []) x)) r) m)))
(deftest every-length-about-the-bound
  (doseq [n (range 0 71) f [identity #(rem % 3) #(rem % 8) odd? (constantly nil) str]]
    (let [v (vec (range n)) calls (atom []) g (fn [x] (swap! calls conj x) (f x))]
      (is (= (model f v) (group-by f v)))
      (is (= (group-by f v) (group-by g (list* v))))
      (is (= v @calls))
      (is (every? vector? (vals (group-by f (map identity v))))))))
(deftest a-throw-at-an-item
  (doseq [n [1 20 32 33 34 70]]
    (is (= "stop" (try (group-by (fn [x] (if (= x (dec n)) (throw (ex-info "stop" {})) x)) (vec (range n))) (catch Exception e (ex-message e)))))))
(deftest the-answer-is-persistent
  (doseq [n [5 32 33 60]] (let [m (group-by odd? (range n)) a (assoc m true :x)] (is (= (filterv odd? (range n)) (get m true))) (is (= :x (get a true))))))
