(ns defn-closure-capture-test
  "U1.4 Shape B: a fn literal nested in a defn captures the defn's locals — params, let bindings, numbers and strings — and a
  closure the defn returns or binds keeps them."
  (:require [clojure.test :refer [deftest is testing]]))

;; Recipe B's Shape B witness (vs/test/l24-d1/probes/w4.vs) and its variants. program_runtime.vs's stage-4 pre-pass
;; ($masplit → $ma_walk → $co_drop, on every fn nested in a single-arity defn) re-mints the nested fn's IRFn meta outside
;; every scope and stored it raw; the scoped emitter's walks kept it into a scope and tossed it, the flush freed it, and the
;; emitter then counted no captures (MEASURED on probe pair 4 dea527b58ef864b5, 2026-10-29: w4 0, the param case 0, the
;; string case "000", the map case (1 2 3), a returned or let-bound closure an INVALID module). $ppheld holds every meta and
;; closedOver vec the pre-pass stores. ae af347a6aa6b9f200 and the shipped 3967497266143636 answer every value below.

(defn- sum-plus-let [xs] (let [y 10] (reduce (fn [a s] (+ a y)) 0 xs)))
(defn- sum-plus-param [xs y] (reduce (fn [a s] (+ a y)) 0 xs))
(defn- cat-let [xs] (let [y "s"] (reduce (fn [a s] (str a y)) "" xs)))
(defn- add-each [xs] (let [y 10] (map (fn [s] (+ s y)) xs)))
(defn- make-const [] (let [y 10] (fn [] y)))
(defn- let-bound [] (let [y 10] (let [h (fn [a] (+ a y))] (h 5))))

(deftest defn-nested-fn-captures
  (testing "a let-bound number captured by a reduce fn (w4)"
    (is (= 30 (sum-plus-let [1 2 3]))))
  (testing "a param captured"
    (is (= 30 (sum-plus-param [1 2 3] 10))))
  (testing "a string captured"
    (is (= "sss" (cat-let [1 2 3]))))
  (testing "captured by a map fn"
    (is (= [11 12 13] (vec (add-each [1 2 3])))))
  (testing "a returned closure"
    (is (= 10 ((make-const)))))
  (testing "a let-bound closure called in place"
    (is (= 15 (let-bound)))))
