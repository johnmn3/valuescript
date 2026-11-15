;; gaps: APF-5 · constraints: C13
;;
;; C13: (dedupe), (distinct) and (keep-indexed f) answer transducers that compose under comp and read through into,
;; sequence, transduce, eduction, x>> and =>> — VSv1 1b37d45e:src/vs/runtime.js:4070-4074 (dedupe/0, tracking the
;; previous item), :4063-4067 (distinct/0, a seen-set), :3698-3703 (keep-indexed/1, an index per item, keeping non-nil
;; (f i x)); Clojure; the carried docstrings (docstring-transducer-arity-test.vs pins ([] [coll]) / ([f] [f coll])).
;; core.vs rows prog--dedupe--0 / prog--distinct--0 / prog--keep-indexed--1 (kinds 16 / 17 / 18, prog-h-hof-xfb4);
;; the seen-set past 4096 items and the index past the 4096 lo/hi wrap are the cases the audit left unverified.
;;
;; On the committed builder (chain10, measured 2026-10-13 7:00 PM ET) the first three deftests are GREEN (R1
;; re-measured: [1 2], [1 2 3], [[0 :a] [1 :b]]; chain10 carries the first round's rows). The file stays in
;; test-xfail/ only until a builder carrying L06's core.vs runs the compose deftest beside C9's leading-nil fix; then
;; it moves back to vs/test/vs/auto-parallel/.
(ns auto-parallel.transducer-arities-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest dedupe-transducer-arity
  (testing "(dedupe) answers a transducer removing consecutive duplicates"
    (is (= [1 2 3 4] (into [] (dedupe) [1 1 2 2 3 3 4 4])))
    (is (= '(2 3 4) (sequence (comp (dedupe) (map inc)) [1 1 2 2 3])))))

(deftest distinct-transducer-arity
  (testing "(distinct) answers a stateful transducer holding a seen-set"
    (is (= [1 2 3 4 5] (into [] (distinct) [1 2 1 3 2 4 3 5])))))

(deftest keep-indexed-transducer-arity
  (testing "(keep-indexed f) answers a transducer keeping non-nil (f i x)"
    (is (= [[0 :a] [2 :c]]
           (into [] (keep-indexed (fn [i x] (when (even? i) [i x]))) [:a :b :c :d])))))

(deftest l06-c13-transducer-arities-compose
  (is (= [1 2 3] (vec (x>> [1 1 2 2 3 3] (dedupe)))))
  (is (= [2 3 4] (vec (=>> [1 1 2 2 3 3] (dedupe) (map inc)))) "single chunk")
  (is (= 3 (count (eduction (distinct) [1 1 2 2 3 3]))))
  (is (= 12 (transduce (comp (keep-indexed (fn [i x] (when (even? i) x))) (map inc)) + 0 [1 2 3 4 5 6]))
      "items 1,3,5 -> 2+4+6")
  (is (= 5000 (count (into [] (distinct) (map #(mod % 5000) (range 20000))))) "the seen-set past 4096")
  (is (= 4097 (count (into [] (keep-indexed (fn [i x] (when (< i 4097) i))) (range 5000))))
      "the index past the 4096 lo/hi wrap"))
