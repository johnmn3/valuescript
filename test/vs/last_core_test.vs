(ns last-core-test
  "`clojure.core/last` on the compiled path. The test/vs/wasm/parse_* and
   phase_w4_roundtrip suites use it; when it once threw (a cold stub in the
   retired JS host), they reported zero assertions, so this file keeps it pinned."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest last-over-a-vector
  (testing "the last element, and the one-element and empty edges"
    (is (= 3 (last [1 2 3])))
    (is (= 1 (last [1])))
    (is (nil? (last [])))
    (is (nil? (last nil)))))

(deftest last-over-a-list
  (testing "a seq, not only an indexed collection"
    (is (= :c (last (list :a :b :c))))
    (is (= 5 (last (range 1 6))))))

(deftest last-is-not-the-z5-stub
  (testing "calling it does not throw the cold-stub error"
    (is (= 2 (last [1 2])))))
