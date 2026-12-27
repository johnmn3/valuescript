;; lost_names_test.vs: a `--load` write is refused when a form whose text stands loses a record (toolchain/records.vs
;; lost-names). A record without a name of its own (`<ns>/__form<j>`) is numbered by its form's place in the file: a form put
;; in above it moves the number and loses nothing. MEASURED before (2026-12-27, usermanager's controllers/user.clj with one
;; function put in under its ns form): refused, "RECORDS-LOST … __form4".
(ns lost-names-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.records :as records]))

(def say "(println 1)")
(def f "(defn f [] 1)")
(defn dig [t] (str "sha256:" (records/sha t)))
(def text (str "(ns k)\n" "(defn z [] 0)\n" say "\n" f))
(defn unit [nm t] (let [s (.indexOf text t)] (atom {:name nm :s s :e (+ s (count t))})))
;; before: the statement was the second form and is the third now
(def have {"k/__form2" ["k.clj" (dig say) nil nil] "k/f" ["k.clj" (dig f) nil nil]})
(def stand {"k.clj" #{(dig say) (dig f)}})
(defn lost [& units]
  (@#'records/lost-names "/no/such/records" have {"k.clj" (set (map (fn [u] (:name @u)) units))} stand
                         {:k ["k.clj"] :m {"k.clj" (vec units)}} [] {"k.clj" text}))

(deftest a-form-put-in-above-loses-nothing
  (is (= [] (lost (unit "k/__form3" say) (unit "k/f" f)))))

(deftest a-record-that-is-gone-is-named
  (testing "a name"
    (is (= [["k.clj" "k/f"]] (lost (unit "k/__form3" say)))))
  (testing "a statement's, though another form has a record of its old number"
    (is (= [["k.clj" "k/__form2"]] (lost (unit "k/f" f)))))
  (testing "nothing written of the file: nothing to lose"
    (is (= [] (@#'records/lost-names "/no/such/records" have {} {} {:k [] :m {}} [] {})))))
