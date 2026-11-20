;; split_lines_contract_test.vs — clojure.string/split-lines' contract, pinned before it becomes one kernel row
;; (vanilla speed unit, 2026-11-10: core.vs prog--clojure-string--split-lines answers (rt-cs-split s "\n" 1) for every
;; string — the arm it already took for a rope and for "" — instead of the LineRange walk, which MEASURED 20.8 s of a
;; 5M-row split against 9.5 s for the kernel row; the speed lane's scratch speed/split/). The answer is the JVM's:
;; Java's String.split over #"\r?\n" — a \r before each \n left out, trailing empty lines dropped, "" one empty line —
;; as a VECTOR of plain strings. The 22 cases are the split reader's p4 (speed/split/p4/p4.vs), where the shipped
;; LineRange arm, rt-cs-split and the JVM agreed on all 22 (2026-11-09 11:45 PM ET, pair ef1da003).
(ns split-lines-contract-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(def big (apply str (repeat 20000 "x")))

(def cases
  [["" [""]] ["\n" []] ["\r\n" []] ["a" ["a"]] ["a\n" ["a"]] ["a\r\n" ["a"]] ["a\r" ["a\r"]] ["a\r\r\n" ["a\r"]]
   ["\n\na" ["" "" "a"]] ["a\n\n\n" ["a"]] ["a\r\nb\r\n" ["a" "b"]] ["\r" ["\r"]] ["a\n\r\nb" ["a" "" "b"]]
   ["\r\n\r\n" []] [" \n" [" "]] ["a\nb" ["a" "b"]] ["\na" ["" "a"]] ["é\nü\r\n" ["é" "ü"]] ["x\ry\nz" ["x\ry" "z"]]
   [(str big "\nb\n") [big "b"]] [(str "a\n" big) ["a" big]] [(str big "\r\n\r\n") [big]]])

(deftest split-lines-answers-the-jvm-lines
  (doseq [[s want] cases]
    (is (= want (str/split-lines s)) (pr-str (subs s 0 (min 24 (count s)))))))

(deftest split-lines-answers-a-vector-of-strings
  (doseq [[s _] cases]
    (let [v (str/split-lines s)]
      (is (vector? v) (pr-str (subs s 0 (min 24 (count s)))))
      (is (every? string? v) (pr-str (subs s 0 (min 24 (count s))))))))

(deftest split-lines-matches-the-kernel-row
  (testing "the arm split-lines takes for a rope and for \"\" — the one row after the change"
    (doseq [[s _] cases]
      (is (= (vs.core/rt-cs-split s "\n" 1) (str/split-lines s)) (pr-str (subs s 0 (min 24 (count s))))))))

(deftest split-lines-counts-and-indexes
  (let [v (str/split-lines "alpha\nbeta\r\ngamma\n\n")]
    (is (= 3 (count v)))
    (is (= "beta" (nth v 1)))
    (is (= "gamma" (peek v)))
    (is (= ["alpha" "beta"] (subvec v 0 2)))))
