(ns k6-spread-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE LINK's spread and pack past eight args on THE DEFAULT CORE (boot.vs $lk_dspread (1b) / (1c), $lk_pkarm's arm past
;; eight; program_runtime.vs's pack tail and clo_pname). A call of nine args or more is a spread site `S &N`; an apply past
;; eight packs. MEASURED before (2026-12-09, the shipped pair da57e7541ab9dac5, which the K6 deferral 761def0a10 left
;; without these steps): `(str 1 … 13)` in a program read `RUN-TRIP form 3 cohost.core/str &13` (cohost.core/str is
;; `(def str clojure.core/str)`, a value def), and the dev image's own link tripped `cohost.core/str &13` in
;; kernel-assemble — next.jdbc's insert! builds its SQL with a nine-arg str.

(defn mv ([x] x) ([x y] [x y]) ([x y & more] (count more)))
(defn only-rest [& xs] (count xs))

(deftest a-split-defns-rest-arm-past-eight
  (is (= 7 (mv 1 2 3 4 5 6 7 8 9)))
  (is (= 10 (mv 1 2 3 4 5 6 7 8 9 10 11 12)))
  (is (= 9 (only-rest 1 2 3 4 5 6 7 8 9))))

(deftest a-value-def-past-eight
  (is (= "123456789" (str 1 2 3 4 5 6 7 8 9)))
  (is (= "12345678910111213" (str 1 2 3 4 5 6 7 8 9 10 11 12 13)))
  (is (= "INSERT INTO t (c) VALUES (?) x" (str "INSERT INTO " "t" " (" "c" ")" " VALUES (" "?" ")" (str " " "x")))))

(deftest apply-past-eight
  (is (= "01234567891011" (apply str (range 12))))
  (is (= 1 (apply min [5 4 3 1 2])))
  (is (= 1 (apply min [9 8 7 6 5 4 3 1 2])))
  (is (= 7 (apply mv [1 2 3 4 5 6 7 8 9])))
  (is (= 9 (apply only-rest [1 2 3 4 5 6 7 8 9]))))
