(ns u7-ns-certs-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.2): a namespace whose attr map asks for certificates
   ({:vs.cost/certs true}) gets one on each of its definitions, with no claim on the definition. The analyzer hands the
   ns attr map to vs.cost.infer/analyzer-certificate as text; vs-form-to-string, which keeps no keyword namespace,
   printed it {:certs true}, so the request was lost. MEASURED before (2026-12-16, probe pair 3de2203944d8f779 of
   ts/unit-7 3c10513e215): cert-of nil, the var's meta (:arglists :name :ns). The producer: vs.analyzer/cost-form-text."
  {:vs.cost/certs true}
  (:require [vs.cost.check :as check]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))

(deftest an-ns-that-asks-for-certificates-gets-one-per-definition
  (let [cert (check/cert-of #'long-add)]
    (is (string? cert) "the ns attr map's :vs.cost/certs reaches the analyzer")
    (is (str/starts-with? (str cert) "cost v1 "))
    (is (:ok (check/check cert)))))
