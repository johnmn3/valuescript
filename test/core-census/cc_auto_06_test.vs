;; CC-AUTO-06 — `auto-ns` whole-namespace rewrite.
;;
;; Severity: missing (gap doc §12-F).
;; Steps: in a test ns, (auto-ns (defn g [c] (for [x c] (* x x)))); (g [1 2 3]) → [1 4 9]
;;   with the `for` parallelized per VSv1 rules.
;; Expected (VSv1): top-level forms walked; ->>/-> become auto>>/auto>; simple
;;   for/doseq parallelized (1b37d45e:src/vs/macros.js:1866, :2234).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `auto-ns`.
(ns cc-auto-06-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-ns-whole-namespace-rewrite
  (testing "top-level forms are walked; ->> becomes the auto-optimized equivalent"
    (auto-ns (defn auto-ns-f [c] (->> c (map inc))))
    (is (= '(2 3 4) (auto-ns-f [1 2 3]))))
  (testing "for is parallelized per VSv1 rules; semantics preserved"
    (auto-ns (defn auto-ns-g [c] (for [x c] (* x x))))
    (is (= [1 4 9] (auto-ns-g [1 2 3])))))
