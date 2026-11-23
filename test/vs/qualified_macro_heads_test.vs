(ns qualified-macro-heads-test
  "A macro named through its namespace is that macro, spelled out or through an alias, as Clojure resolves it:
   clojure.test's deftest / is / testing / are written `clojure.test/…` or `t/…`, and a clojure.core macro written
   `clojure.core/…`. MEASURED before (lane D4, 2026-11-22 ET, pair 9556c54e): the two clojure.test spellings analyzed
   as calls, `X 2 0 … Unable to resolve symbol: <test name> in this context` (analyzer.vs macro-head-name takes a bare
   head only; carried-macro? names no clojure.test macro) — jolt/compile-forms, whose load-string text spells
   clojure.test/deftest, could not run. The fix: analyzer.vs clj-test-head?, an arm of vs-analyze-list beside the
   clojure.core one."
  (:require [clojure.test :as t :refer [deftest is]]))

(clojure.test/deftest qualified-clojure-test-macros
  (clojure.test/is (= 2 (+ 1 1)))
  (clojure.test/testing "a qualified testing"
    (clojure.test/is (= 3 (+ 1 2))))
  (clojure.test/are [x y] (= x y)
    1 1
    :k :k))

(t/deftest aliased-clojure-test-macros
  (t/is (= 4 (* 2 2)))
  (t/testing "an aliased testing"
    (t/is (= :a (first [:a]))))
  (t/are [x] (pos? x)
    1 2))

(deftest a-fully-qualified-core-macro
  (is (= :w (clojure.core/when true :w)))
  (is (nil? (clojure.core/when false :w)))
  (is (= 2 (clojure.core/-> 1 inc)))
  (is (= :b (clojure.core/cond false :a :else :b))))

(deftest qualified-and-bare-agree
  (is (= (clojure.test/is (= 1 1)) (is (= 1 1)))))
