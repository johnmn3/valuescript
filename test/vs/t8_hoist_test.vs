;; t8_hoist_test.vs — T8 hoist (2026-12-03, GEOMEAN-LEVERS §4.1 T8): a clojure.core fn read as a VALUE in a loop body is
;; read once at loop entry (analyzer.vs h8-loop-site). Every answer is the loop as written: a shadowing binding, a case
;; constant, a var form, a quoted symbol and a with-redefs inside the loop keep their meaning.
(ns t8-hoist-test
  (:require [clojure.test :refer [deftest is]]))

(defn swap-sum [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))
(defn upd [ks] (loop [m {} ks ks] (if (seq ks) (recur (update m (first ks) (fnil inc 0)) (rest ks)) m)))
(defn handed [v] (loop [i 0 acc []] (if (< i (count v)) (recur (inc i) (conj acc (mapv inc (nth v i)))) acc)))
(defn shadow [n] (loop [i 0 out []] (if (< i n) (let [inc (fn [x] (* 10 x))] (recur (+ i 1) (conj out (map inc [i])))) out)))
(defn cased [ops] (loop [ops ops out []] (if (seq ops) (recur (rest ops) (conj out (case (first ops) + :plus - :minus :other))) out)))
(defn quoted [n] (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out 'inc (var inc))) out)))
(defn redef [n] (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out (with-redefs [identity (fn [_] :r)] (map identity [i])))) out)))
(defn nested [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (loop [j 0 b a] (if (< j i) (recur (inc j) (reduce + b [j])) b))) a)))

(deftest a-core-value-read-hoists
  (is (= 45 (swap-sum 10)))
  (is (= {:a 2 :b 1} (upd [:a :b :a])))
  (is (= [[2 3] [4]] (handed [[1 2] [3]])))
  (is (= 120 (nested 10))))

(deftest every-meaning-kept
  (is (= [[0] [10] [20]] (mapv vec (shadow 3))))
  (is (= [:plus :minus :other] (cased '[+ - *])))
  (is (= ['inc #'inc] (quoted 1)))
  (is (= [[:r]] (mapv vec (redef 1)))))
