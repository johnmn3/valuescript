;; vs-test-timeout: 400
(ns rvs.harness-test
  "rvs.harness — the three-way key-equality harness: verdicts, the PROVEN rule, and reading engine A's outputs and
   {:source :keys} tables. New namespace: no records."
 
  (:require [clojure.test :refer [deftest is testing]]
            [rvs.harness :as h]
            [rvs.targets :as t]))

(def targets (filterv (fn [x] (some #(= % :vs) (:sisters x))) (t/read-targets "bazel/rules_vs/test/fixtures/miniature-targets.edn")))
(def expected {"//src/mini:mini.app" "a0338f801061911b3cc0b36b4492302ffad8af5a3cf268d0865aa7aac5fd3c03"
               "//src/mini:mini.core" "685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379"
               "//src/mini:mini.unused" "7a083cd9f25dbf0abe58a60b89ec0a72592dc2876c4f3349e5b6f5955a84e0c1"})
(def labels (keys expected))

(deftest spec-keys-are-the-converged-ones
  (is (= expected (h/spec-table targets "test/fixtures/build/mini")))
  (is (= expected (h/spec-table (reverse targets) "test/fixtures/build/mini")) "insertion order does not matter"))

(deftest verdicts
  (is (= :equal (h/verdict ["a" "a" "a"])))
  (is (= :partial (h/verdict ["a" nil "a"])))
  (is (= :differ (h/verdict ["a" "b" nil])))
  (is (= :missing (h/verdict [nil nil]))))

(deftest proven-rule
  (testing "PROVEN: engine-a, engine-b and generator present, every target equal"
    (let [r (h/compare-sources [[:spec expected] [:engine-a expected] [:engine-b expected] [:generator expected]] labels)]
      (is (:proven? r)) (is (= 0 (:exit r))) (is (= 3 (get-in r [:counts :equal])))))
  (testing "NEGATIVE: one doctored key -> differ, exit 1, not PROVEN"
    (let [bad (assoc expected "//src/mini:mini.core" "00")
          r (h/compare-sources [[:spec expected] [:engine-a bad] [:engine-b expected] [:generator expected]] labels)]
      (is (not (:proven? r))) (is (= 1 (:exit r))) (is (= 1 (get-in r [:counts :differ])))))
  (testing "NEGATIVE: an absent engine -> OWED (not PROVEN), exit 0"
    (let [r (h/compare-sources [[:spec expected] [:engine-a expected] [:engine-b nil] [:generator expected]] labels)]
      (is (not (:proven? r))) (is (= 0 (:exit r))) (is (= [:engine-b] (:absent r)))))
  (testing "NEGATIVE: a missing target in one engine -> partial, not PROVEN"
    (let [r (h/compare-sources [[:engine-a (dissoc expected "//src/mini:mini.app")] [:engine-b expected] [:generator expected]] labels)]
      (is (not (:proven? r))) (is (= 1 (get-in r [:counts :partial]))))))

(deftest reads-sources
  (testing "a {:source :keys} table (the generator's committed keys.edn)"
    (is (= [:generator-table expected] (h/read-source targets "generator-table=bazel/rules_vs/examples/miniature/bazel/gen/keys.edn"))))
  (testing "engine A's own .vs.key.edn outputs (the venue W3C-2 bin)"
    (is (= [:engine-a expected] (h/read-source targets "engine-a=bazel/rules_vs/docs/evidence/venue-w3/bin"))))
  (testing "an absent table is absent, not empty-equal"
    (is (= [:x nil] (h/read-source targets "x=no/such/table.edn")))
    (is (= [:y nil] (h/read-source targets "y=no/such/dir")))))
