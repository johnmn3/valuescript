;; A library function whose arities past its exact rows are one spread row (clojure.set/union) called as a VALUE with four
;; arguments or more: by name through a local, through its var, by apply, by partial, as an argument.
;; MEASURED before (2026-12-27): a linked program threw "Don't know how to create ISeq from: object", a program run from its
;; records "Wrong number of args (4) passed to a fn"; the direct call was right in both.
(ns library-fn-value-past-three-args-test
  (:require [clojure.test :refer [deftest is]]
            [clojure.set :as st]))

(deftest by-value
  (is (= #{1 2 3 4} (let [f st/union] (f #{1} #{2} #{3} #{4}))))
  (is (= #{1 2 3 4 5} (let [f st/union] (f #{1} #{2} #{3} #{4} #{5}))))
  (is (= #{1} (let [f st/intersection] (f #{1 2} #{1 3} #{1 4} #{1 5}))))
  (is (= #{5} (let [f st/difference] (f #{1 2 3 4 5} #{1} #{2} #{3} #{4})))))

(deftest past-eight-args
  (is (= #{1 2 3 4 5 6 7 8 9} (let [f st/union] (f #{1} #{2} #{3} #{4} #{5} #{6} #{7} #{8} #{9})))))

(deftest by-var-apply-partial-argument
  (is (= #{1 2 3 4 5} (#'st/union #{1} #{2} #{3} #{4} #{5})))
  (is (= #{1 2 3 4} (apply st/union [#{1} #{2} #{3} #{4}])))
  (is (= #{1 2 3 4 5} ((partial st/union #{1} #{2} #{3}) #{4} #{5})))
  (is (= #{1 2 3 4} ((fn [g] (g #{1} #{2} #{3} #{4})) st/union))))

(deftest a-count-it-does-not-take-still-throws
  (is (thrown? clojure.lang.ArityException (let [f st/subset?] (f #{1} #{2} #{3} #{4})))))
