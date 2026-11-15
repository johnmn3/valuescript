(ns pkt-b4-case-condp-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet B4 (test/up1-conformance/WORK-ITEMS.md): `case` and `condp` with no clause taking the value raise
;; Clojure's IllegalArgumentException, "No matching clause: <the value>" — a THROWABLE a `catch` selects by class (A3's
;; exception model). Before (builder f87257fc) both built `(new js/Error …)` with the class symbol spelled whole, the
;; host `new` stayed, and a linked program trapped at LEG!host.construct-1, past every `try`. condp also gains Clojure's
;; `test :>> f` clause and evaluates its predicate expression once. Operands go through `id` so no fold sees a constant.

(defn- id [x] x)

(defn- raised [f] (try (f) :no-throw (catch Throwable e e)))

(deftest case-without-a-match-raises
  (testing "the class and the message"
    (is (= "java.lang.IllegalArgumentException" (:vs-type (raised #(case (id 3) 1 :a 2 :b)))))
    (is (= "No matching clause: 3" (ex-message (raised #(case (id 3) 1 :a 2 :b)))))
    (is (= "No matching clause: :z" (ex-message (raised #(case (id :z) :a 1 (:b :c) 2))))))
  (testing "a catch selects it by class"
    (is (= :iae (try (case (id 9) 1 :one) (catch IllegalArgumentException e :iae))))
    (is (= :rte (try (case (id 9) 1 :one) (catch RuntimeException e :rte)))))
  (testing "a default clause still answers, and a match answers its result"
    (is (= :dflt (case (id 3) 1 :a :dflt)))
    (is (= :b (case (id 2) 1 :a 2 :b)))
    (is (= :many (case (id 7) (5 6 7) :many :none)))))

(deftest condp-without-a-match-raises
  (is (= "java.lang.IllegalArgumentException" (:vs-type (raised #(condp = (id 5) 1 :a 2 :b)))))
  (is (= "No matching clause: 5" (ex-message (raised #(condp = (id 5) 1 :a 2 :b)))))
  (is (= :big (condp < (id 5) 10 :huge 3 :big)))
  (is (= :dflt (condp = (id 5) 1 :a :dflt))))

(deftest condp-result-fn-clause
  (testing "`test :>> f` calls f on the predicate's truthy answer"
    (is (= 2 (condp some (id [1 2 3]) #{0 9} :>> identity #{2 7} :>> identity)))
    (is (= 3 (condp some (id [1 2 3]) #{0 9} :>> identity #{2 7} :>> inc)))
    (is (= :none (condp some (id [1 2 3]) #{0 9} :>> identity :none))))
  (testing "a :>> clause mixes with plain ones"
    (is (= :plain (condp = (id 4) 1 :>> (fn [x] [:fn x]) 4 :plain)))))

(deftest condp-evaluates-its-predicate-once
  (let [n (atom 0)
        pick (fn [] (swap! n inc) =)]
    (is (= :c (condp (pick) (id 3) 1 :a 2 :b 3 :c)))
    (is (= 1 @n))))
