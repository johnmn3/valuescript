;; burndown-bucket-b, register item 5: the -transducer-arity? truth table,
;; the new def from vs.macros copied VERBATIM below (its only dependency is
;; -val-eq over a head-name string and an argument count; on that domain
;; -val-eq coincides with =, which is what pv-eq stands in for here).
;; The end-to-end regression is burndown_probe_two_test.vs, which walls
;; (NullPointerException) on the pre-fix builder and must pass on a builder
;; carrying the fixed vs.macros records.
(ns burndown-probe-arity-test
  (:require [clojure.test :refer [deftest testing is]]))

(defn- pv-eq [a b] (= a b))

(defn- -transducer-arity? [nm argc]
  (cond
    (or (pv-eq nm "dedupe") (pv-eq nm "distinct") (pv-eq nm "cat"))
    (pv-eq argc 0)
    (or (pv-eq nm "partition-all") (pv-eq nm "halt-when"))
    (or (pv-eq argc 1) (pv-eq argc 2))
    :else (pv-eq argc 1)))

(deftest transducer-arity-table
  (testing "the register's case: (map apply [identity identity]) is argc 2, not a transducer"
    (is (false? (-transducer-arity? "map" 2))))
  (testing "ordinary one-argument transducer forms stay transducible"
    (is (true? (-transducer-arity? "map" 1)))
    (is (true? (-transducer-arity? "filter" 1)))
    (is (true? (-transducer-arity? "remove" 1)))
    (is (true? (-transducer-arity? "keep" 1)))
    (is (true? (-transducer-arity? "mapcat" 1)))
    (is (true? (-transducer-arity? "take" 1)))
    (is (true? (-transducer-arity? "drop" 1)))
    (is (true? (-transducer-arity? "take-while" 1)))
    (is (true? (-transducer-arity? "drop-while" 1)))
    (is (true? (-transducer-arity? "take-nth" 1)))
    (is (true? (-transducer-arity? "partition-by" 1)))
    (is (true? (-transducer-arity? "replace" 1)))
    (is (true? (-transducer-arity? "map-indexed" 1)))
    (is (true? (-transducer-arity? "keep-indexed" 1)))
    (is (true? (-transducer-arity? "random-sample" 1))))
  (testing "zero-argument heads: only argc 0"
    (is (true? (-transducer-arity? "dedupe" 0)))
    (is (true? (-transducer-arity? "distinct" 0)))
    (is (true? (-transducer-arity? "cat" 0)))
    (is (false? (-transducer-arity? "dedupe" 1))))
  (testing "one-or-two-argument heads"
    (is (true? (-transducer-arity? "partition-all" 1)))
    (is (true? (-transducer-arity? "partition-all" 2)))
    (is (false? (-transducer-arity? "partition-all" 3)))
    (is (true? (-transducer-arity? "halt-when" 1)))
    (is (true? (-transducer-arity? "halt-when" 2))))
  (testing "over-argument seq calls thread plainly (the written-out form's semantics)"
    (is (false? (-transducer-arity? "filter" 2)))
    (is (false? (-transducer-arity? "take" 2)))
    (is (false? (-transducer-arity? "replace" 2)))))
