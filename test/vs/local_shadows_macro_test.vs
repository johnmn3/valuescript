(ns local-shadows-macro-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-2 F3 (FIXES-dfound.md): a local shadows a macro, or a macro-like special head, of its name — as in
;; Clojure. `(let [ns (fn [x] (inc x))] (ns 1))` was an emit gap and the same with `binding` an analyze trip
;; (`X 2 0 … ex-info`, the macro expanded over the call). The true special forms are never shadowed.

(def ^:dynamic *depth* 0)

(deftest a-local-shadows-a-macro-head
  (let [ns (fn [x] (inc x))] (is (= 2 (ns 1))))
  (let [binding (fn [x] (* 2 x))] (is (= 6 (binding 3))))
  (let [when (fn [a b] (+ a b))] (is (= 3 (when 1 2))))
  (is (= 5 ((fn [let] (let 4)) inc)))
  (is (= 9 (loop [fn (fn [x] (* x x)) i 0] (if (< i 1) (recur fn (inc i)) (fn 3)))))
  (letfn [(ns [x] (* 10 x))] (is (= 30 (ns 3))))
  (let [{:keys [binding]} {:binding dec}] (is (= 1 (binding 2))))
  (let [[cond] [(fn [] :c)]] (is (= :c (cond)))))

(deftest the-real-forms-are-unchanged
  (is (= 1 (binding [*depth* 1] *depth*)))
  (is (= :yes (when true :yes)))
  (is (= 3 (let [x 1] (+ x 2))))
  (is (= 4 ((fn [x] (* 2 x)) 2)))
  (is (= 6 (loop [i 0 acc 0] (if (< i 4) (recur (inc i) (+ acc i)) acc)))))
