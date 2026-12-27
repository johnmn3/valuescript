(ns swap-wide-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The arms of an atom write that only some programs use are made by the entry that needs them, not by the write
;; (core.vs prog-h-state-spread!, prog--add-watch--3; 2026-12-22, gate 10: written in the write itself they linked vs.core's
;; every rest fn into any program with an atom). Each entry below must make its own.

(deftest swap-of-five-and-more-operands
  (is (= 15 (let [a (atom 1)] (swap! a + 2 3 4 5))))
  (is (= 21 (let [a (atom 1)] (swap! a + 2 3 4 5 6))))
  (is (= [0 1 2 3] (let [a (atom [0])] (swap! a conj 1 2 3) @a)))
  (is (= [1 2 3 4 5] (let [a (atom 1)] (swap! a (fn [o w x y z] [o w x y z]) 2 3 4 5))))
  (is (= 10 (let [a (atom 0)] (apply swap! a + [1 2 3 4])))))

(deftest swap-vals-of-five-operands
  (is (= [1 15] (let [a (atom 1)] (swap-vals! a + 2 3 4 5)))))

(def wide-var 1)
(deftest alter-var-root-of-five-operands
  (is (= 10 (alter-var-root #'wide-var + 2 3 4)))
  (is (= 20 (apply alter-var-root #'wide-var + [1 2 3 4]))))

(deftest alter-meta-of-five-operands
  (is (= {:a 1 :b 2} (select-keys (alter-meta! #'wide-var assoc :a 1 :b 2) [:a :b])))
  (is (= {:a 1 :b 2} (let [a (atom 0)] (select-keys (alter-meta! a assoc :a 1 :b 2) [:a :b])))))

(deftest a-watch-of-every-callable-kind
  (testing "a fn, a rest fn, and a throwing fn"
    (is (= [[:k 0 1]] (let [a (atom 0) log (atom [])]
                        (add-watch a :k (fn [k r o n] (swap! log conj [k o n]))) (swap! a inc) @log)))
    (is (= [[:k 0 1]] (let [a (atom 0) log (atom [])]
                        (add-watch a :k (fn [k & more] (swap! log conj [k (second more) (nth more 2)]))) (reset! a 1) @log)))
    (is (= "watch" (let [a (atom 0)]
                     (add-watch a :k (fn [k r o n] (throw (ex-info "watch" {}))))
                     (try (swap! a inc) (catch :default e (ex-message e)))))))
  (testing "watches run in order, and a removed one does not"
    (is (= [:a :b :b] (let [a (atom 0) log (atom [])]
                        (add-watch a :a (fn [k _ _ _] (swap! log conj k)))
                        (add-watch a :b (fn [k _ _ _] (swap! log conj k)))
                        (swap! a inc) (remove-watch a :a) (swap! a inc) @log)))))

(deftest an-unseqable-first-is-an-illegal-argument
  (is (= :iae (try (first 5) (catch IllegalArgumentException e :iae)))))
