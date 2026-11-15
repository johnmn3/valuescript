;; validator_install_repro_test.vs — RED-FIRST minimal case for the validator-install bug:
;; set-validator! must validate the CURRENT value at install and throw when the new validator
;; rejects it (Clojure ARef.setValidator). Masked until 2026-10-14 by the retire_oracle_pins
;; OOM; the pins row: "a validator in force when another is installed over a value it rejects".
(ns validator-install-repro-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- attempt [f]
  (try (f) :no-error
       (catch Exception e :caught)))

(deftest install-rejecting-validator-throws
  (testing "a validator that rejects the atom's current value throws at install, installs nothing"
    (let [a (atom {:x -1})]
      (is (= :caught (attempt #(set-validator! a (fn [v] (pos? (:x v))))))
          "set-validator! should throw when the new validator rejects the current value")
      (is (nil? (get-validator a)) "a rejected install leaves no validator in force"))))

(deftest install-false-validator-throws
  (testing "a validator that answers false for the current value throws at install"
    (let [a (atom 5)]
      (is (= :caught (attempt #(set-validator! a (fn [v] false))))
          "set-validator! should throw when the validator answers false"))))

(deftest pins-shape-second-install-throws
  (testing "the retire_oracle_pins row's shape: one validator in force, a second installed over a value it rejects"
    (let [a (atom {})]
      (swap! a assoc :rej :reject)
      (is (= :no-error (attempt #(set-validator! a (fn [v] true)))) "an accepting validator installs")
      (is (= :caught (attempt #(set-validator! a (fn [v] (not= :reject (get v :rej))))))
          "the second validator rejects the current value: install must throw")
      (is (some? (get-validator a)) "the first validator is still in force after the rejected install"))))

(deftest accepting-install-and-write-rejection-shape
  (testing "control: an accepting validator installs; a later rejected write throws as before"
    (let [a (atom {:x 10})]
      (is (= :no-error (attempt #(set-validator! a (fn [v] (pos? (:x v)))))))
      (is (= :caught (attempt #(reset! a {:x -1}))) "reset! to a rejected value throws")
      (is (= 10 (:x @a)) "the rejected write left the value alone"))))

(deftest var-install-rejection
  (testing "the var path: set-validator! on a var whose root the validator rejects"
    (def repro-var {:k :reject})
    (is (= :caught (attempt #(set-validator! #'repro-var (fn [v] (not= :reject (:k v))))))
        "set-validator! on a var should throw when the validator rejects the root value")))

(deftest ref-install-rejection
  (testing "the ref path: a ref is an atom block whose aux map holds its validator"
    (let [r (ref {:k :reject})]
      (is (= :caught (attempt #(set-validator! r (fn [v] (not= :reject (:k v))))))
          "set-validator! on a ref should throw when the validator rejects the current value"))))

(deftest volatile-install-rejection
  (testing "the volatile path, if it shares the install code"
    (let [v (volatile! {:x -1})]
      (is (= :caught (attempt #(set-validator! v (fn [v] (pos? (:x v))))))
          "set-validator! on a volatile should throw when the validator rejects the current value"))))
