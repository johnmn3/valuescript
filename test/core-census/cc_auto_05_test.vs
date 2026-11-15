;; CC-AUTO-05 — `auto-defn` transducifies the defn body.
;;
;; Severity: missing (gap doc §12-F).
;; Steps: (auto-defn f [x] (->> x (map inc) (filter odd?))); (f (range 5)) → (1 3 5);
;;   docstring arity (auto-defn f "doc" [x] …) also works.
;; Expected (VSv1): behaves like defn with the body auto-walked
;;   (1b37d45e:src/vs/macros.js:1833, :2233).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `auto-defn`.
(ns cc-auto-05-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-defn-transducifies
  (testing "defines a fn whose body is auto-walked"
    (auto-defn auto-f [x] (->> x (map inc) (filter odd?)))
    (is (= '(1 3 5) (auto-f (range 5))))))
  (testing "docstring arity works"
    (auto-defn auto-g "docstring" [x] (->> x (map inc)))
    (is (= '(2 3) (auto-g [1 2]))))
