;; vs-test-timeout: 600
(ns rvs.determinism-test
  "rvs.determinism — the harness's order enumeration and diff, and the in-process proof on the miniature: every valid
   order plus the worker-protocol pass give one byte-identical output table. (The cross-process half is the CLI,
   determinism.vs run ×2 + check; see docs/REPORT.md.) New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [rvs.determinism :as d]
            [rvs.rule :as rule]))

(def targets (rule/vs-targets "bazel/rules_vs/test/fixtures/miniature-targets.edn"))
(def opts {:prefix "test-fixtures/build/mini" :tool "bazel/rules_vs/tools/worker.vs" :pin "bazel/rules_vs/test/fixtures/tree_sha.txt"})

(deftest orders
  (let [os (d/valid-orders targets)]
    (is (= 3 (count os)) "3 targets, mini.app after mini.core: 3 of the 6 permutations")
    (is (every? (fn [o] (let [ls (mapv :label o) at (fn [l] (first (keep-indexed (fn [i x] (when (= x l) i)) ls)))]
                         (< (at "//src/mini:mini.core") (at "//src/mini:mini.app")))) os))))

(deftest diffs
  (is (= [] (d/diff-tables {:outputs {"a" "1"} :keys {"l" "k"}} {:outputs {"a" "1"} :keys {"l" "k"}})))
  (testing "NEGATIVE: a changed output digest and a missing key are both named"
    (is (= [[:outputs "a" "1" "2"] [:keys "l" "k" nil]]
           (d/diff-tables {:outputs {"a" "1"} :keys {"l" "k"}} {:outputs {"a" "2"} :keys {}})))))

(deftest miniature-is-deterministic
  (let [r (d/run-all opts "scratch-w3c/rvs-test/det" targets)]
    (is (= 4 (count (:passes r))) "3 orders + the protocol pass")
    (is (:equal? r))
    (is (= 15 (count (:outputs (:table (first (:passes r)))))) "5 outputs x 3 targets")
    (is (= "685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379"
           (get-in (first (:passes r)) [:table :keys "//src/mini:mini.core"])))))
