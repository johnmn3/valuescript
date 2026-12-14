;; vs-test-timeout: 900
;; gaps: TS-U6.3
(ns vsm-typing-test
  "U6 step 7 (docs/type-system/U6-vsm-model.md §2.4, §6 row 1): unit 1's inference rules — vs.analyzer/ty-rules, the
   rules as data — read against VsM.HasType, the declarative judgment theorem 1 quantifies over. A rule unit 1 uses
   with no HasType constructor is a gap theorem 1 does not cover, so vs.vsm.typing/unit1-rules classes every one, in
   the analyzer's order. A rule unit 1 adds, renames or drops turns this test red until it is classed there; a
   constructor named there that HasType does not have turns it red; and the counts are the measure of step 7, moved
   only by a commit that adds a HasType rule and reclasses what it mirrors."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.analyzer :as an]
            [vs.vsm.kernel :as k]
            [vs.vsm.typing :as typing]))

(deftest every-rule-of-unit-1-is-classed-in-its-order
  (is (= (mapv first (an/ty-rules)) (mapv first typing/unit1-rules))))

(deftest a-class-is-one-of-five-and-its-constructors-agree-with-it
  (doseq [[id cls cs why] typing/unit1-rules]
    (testing id
      (is (contains? #{:mirrored :partial :gap :unmodelled :algorithmic} cls))
      (is (string? why))
      (if (contains? #{:mirrored :partial} cls)
        (is (seq cs) "a mirrored or partial rule names the constructors that mirror it")
        (is (empty? cs) "a gap, an unmodelled form or a step of inference names none")))))

(deftest every-constructor-named-is-a-rule-of-hastype
  (let [hs (set (k/ctors (typing/env) "VsM.HasType"))]
    (doseq [[id _ cs] typing/unit1-rules
            c cs]
      (testing id (is (contains? hs c))))))

(deftest the-counts
  (is (= {:rules 31 :mirrored 2 :partial 3 :gap 13 :unmodelled 4 :algorithmic 9} (typing/unit1-counts)))
  (is (= (typing/unit1-counts) (:unit1 (typing/coverage)))))
