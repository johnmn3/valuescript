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

;; of two (defn f …) in a file the last has f's name, the first is `__form<j>` and has its body under a private name (0x01
;; "hb…#<site>"). MEASURED before (2026-12-30, test/hosts/run-edit p2.vs to p3.vs, and a file of six forms): either of them taken
;; out, RECORDS-LOST, and the program linked whole at every launch
(def body (records/cat* (subs (records/va-name "") 0 1) "hbk/f#7"))
(defn left
  "lost-names of a file: its text now, its records before {name form text}, the names it has after {name form text}, and what the first of
   those names"
  [now before after leaves]
  (let [stand {"k.clj" (set (map (fn [[t]] (dig t)) (records/form-texts now)))}
        us (mapv (fn [[nm t]] (let [s (.indexOf now t)] (atom {:name nm :s s :e (+ s (count t)) :r0 0 :nr 1}))) after)]
    (@#'records/lost-names "/no/such/records" (into {} (map (fn [[nm t]] [nm ["k.clj" (dig t) nil nil]]) before)) {"k.clj" (set (keys after))} stand
                           {:k ["k.clj"] :m {"k.clj" us}} [{:leaves leaves}] {"k.clj" now})))
(def f2 "(defn f [] 2)")
(def twice {"k/__form1" f "k/__form1000001" f body f "k/__form2" say "k/f" f2 "k/__form3" f2 "k/__form4" say})

(deftest one-of-two-definitions-of-a-name-taken-out
  (testing "the second"
    (is (= [] (left (str "(ns k)\n" f "\n" say) twice {"k/f" f "k/__form1" f "k/__form2" say} [[100 "k/f"]]))))
  (testing "the first, and one of two statements of one text"
    (is (= [] (left (str "(ns k)\n" f2 "\n" say) twice {"k/f" f2 "k/__form1" f2 "k/__form2" say} [[100 "k/f"]]))))
  (testing "a body that a record of the write names is a loss"
    (is (= [["k.clj" body]] (left (str "(ns k)\n" f "\n" say) twice {"k/f" f "k/__form1" f "k/__form2" say} [[100 "k/f"] [200 body]]))))
  (testing "a statement's record gone with its two forms standing is a loss"
    (is (= [["k.clj" "k/__form4"]] (left (str "(ns k)\n" f "\n" say "\n" f2 "\n" say) twice (dissoc twice "k/__form4") [[200 body]])))))

;; the other way: a second definition of f put in. The first's record is under its form's number then, or it is lost
(deftest a-record-another-form-s-takes-the-place-of
  (let [once {"k/f" f "k/__form1" f "k/__form2" say} now (str "(ns k)\n" f "\n" say "\n" f2 "\n" say)
        after {"k/__form1" f "k/__form2" say "k/f" f2 "k/__form3" f2 "k/__form4" say}]
    (is (= [["k.clj" "k/f"]] (left now once after [])))
    (is (= [] (left now once (assoc after "k/__form1000001" f body f) [])))))

;; what a loop's guard keeps a function's value under is made by the first form of the file that needs it. MEASURED before
;; (2026-12-30, test/hosts/run-edit p2.vs to p3.vs): made by an edited function ahead of the one that had made it, a loss
(deftest a-helper-another-form-makes
  (let [g "(defn g [v] (reduce + 0 (map inc v)))" now (str "(ns k)\n" f "\n" g)
        before {"k/f" f "k/zhcap_c_reduce" g "k/g" g}]
    (testing "the form before it makes it now"
      (is (= [] (left now before {"k/f" f "k/zhcap_c_reduce" f "k/g" g} [[100 "k/zhcap_c_reduce"]]))))
    (testing "made nowhere, and named"
      (is (= [["k.clj" "k/zhcap_c_reduce"]] (left now before {"k/f" f "k/g" g} [[100 "k/f"] [200 "k/zhcap_c_reduce"]]))))
    (testing "made nowhere, and named by nothing"
      (is (= [] (left now before {"k/f" f "k/g" g} [[100 "k/f"]]))))))

;; the row of a form that has one first is the definition's: its `deps` lines are read from the definition's record
(deftest the-row-of-a-form-with-a-helper-is-the-definition-s
  (let [t "(defn g [v] (reduce + 0 (map inc v)))" row (fn [nm] (@#'records/unit-head t {:name nm :s 0 :e (count t)}))]
    (is (= "k/g" (row "k/reduce__zhcap")))
    (is (= "k/g" (row "k/zhcap_c_reduce")))))
