;; vs-test-timeout: 120
;; gaps: TS-U7.7
(ns u7-record-cert-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.6, step 6): after the landing every record carries its
   certificate inside its digest — `vs.core/prog--identity` (core.vs `(defn prog--identity [x] x)`) has a `cost v1`
   head naming the axiom table, a CIR, an LP and the zero bound, and the checker accepts it from the record's bytes. A
   record keeps its `cost` lines after `inline` and before `layout`. Red today: no record carries a `cost` line
   (records/vs.core/prog--identity/record, read 2026-12-11) and vs.cost.check does not exist."
  (:require [vs.cost.axioms :as axioms]
            [vs.cost.check :as check]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(def path "records/vs.core/prog--identity/record")

(deftest a-core-record-carries-a-checked-certificate
  (let [raw (slurp path)
        ls (str/split-lines raw)
        idx (fn [p] (first (keep-indexed (fn [i l] (when (str/starts-with? l p) i)) ls)))
        r (check/check-record raw)]
    (is (some? (idx "cost v1 ")))
    (is (str/includes? (nth ls (idx "cost v1 ")) (str "axioms=" (axioms/axioms-id))))
    (is (< (idx "cost v1 ") (idx "layout ")) "cost lines sit before the provenance lines")
    (is (:ok r) (pr-str (:refused r)))
    (is (check/lf-zero? (:bound r)))))
