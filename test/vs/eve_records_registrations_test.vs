(ns eve-records-registrations-test
  "The stored records of eve's map, vector, set and list hold every registration their type macro makes.

   A program that uses eve is linked from records/, not from eve's sources, so a call that has no record never runs.
   eve.deftype-proto.macros/register-eve-type! makes four calls for a collection: how a value is read, freed, built and
   written. MEASURED (2026-12-25): the committed records of all four types held only the last, and the first deref of an
   eve atom holding a map threw (records_statements_test.vs has the cause, eve_atom_values_test.vs the program). This
   reads the committed files, so a mint that loses a call again is red in seconds."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(def registrations ["register-type-constructor!" "register-header-disposer!" "register-builder!" "register-coll-writer!"])

(defn- record-text "a committed record's text, or nil" [nsn form]
  (let [r (wasi/path-read (str "/records/" nsn "/" form "/record"))] (if (number? r) nil r)))

(defn- statements
  "the texts of the namespace's statement records: __form<j>, then __form<j>.1, .2 … while there is one"
  [nsn]
  (mapcat (fn [j]
            (let [nm (str "__form" j)]
              (when-let [t (record-text nsn nm)]
                (cons t (take-while some? (map (fn [k] (record-text nsn (str nm "." k))) (range 1 100)))))))
          (range 200)))

(deftest every-collection-is-registered
  (doseq [nsn ["eve.map" "eve.vec" "eve.set" "eve.list"]]
    (let [ts (vec (statements nsn))
          called? (fn [r] (some (fn [t] (str/includes? t (str "\"eve.deftype-proto.serialize/" r "\""))) ts))]
      (is (= registrations (filterv called? registrations)) nsn))))
