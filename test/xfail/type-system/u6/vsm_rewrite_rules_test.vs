;; vs-test-timeout: 900
;; gaps: TS-U6.5
(ns vsm-rewrite-rules-test
  "U6 step 10's hook (docs/type-system/U6-vsm-model.md §3 step 10, §6 row 5): every rewrite the analyzer names in a
   pipeline's certificate (vs.analyzer/pl-laws, read here through `pipeline-explain`) is handed to the model under the
   model's own rule name — vs.vsm.typing/rule-table, the one table, and check-rewrites. Written 2026-12-18 with the
   hook, NOT BUILT, NOT TESTED: it lives here until a pair runs it (test/xfail/type-system/README.md).

   What it holds: the table names only constructors VsM.Rule has, and every one of them; no analyzer name is in it
   twice; every law the analyzer writes for these sites is a row of it, so a law unit 5 adds or renames turns this
   red until it is read against VsM.Rule; and the verdict of each rewrite is what the model holds of its rule today —
   :instance-unchecked for the two rules with a constructor in VsM.RuleApplies (never-build, reuse), :no-instance for
   the six without one, :unmodelled where no rule is named. No verdict says a site is sound: check-rewrites does not
   check that a site is an instance of its rule (its docstring), and VsM.rewrite_sound covers 2 of the 8 rules."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.vsm.kernel :as k]
            [vs.vsm.typing :as typing]))

;; ── the sites: one description each (the first of what pipeline-explain answers)
(defn- x-into [] (pipeline-explain (into [] (map inc) [1 2 3])))
(defn- x-reduce [n] (pipeline-explain (reduce + 0 (map inc (filter even? (range n))))))
(defn- x-take [n] (pipeline-explain (reduce + 0 (take 3 (map inc (range n))))))
(defn- x-mapcat [xs] (pipeline-explain (into [] (mapcat (fn [x] [x x])) xs)))
(defn- x-count [xs] (pipeline-explain (count (filter even? xs))))
(defn- x-transduce [xs] (pipeline-explain (transduce (comp (map inc) (remove odd?)) + 0 xs)))

(defn- sites [] (vec (concat (x-into) (x-reduce 5) (x-take 9) (x-mapcat [1 2]) (x-count [1 2 3]) (x-transduce [1 2 3]))))

(deftest the-table-names-vsm-rules
  (let [rules (vec (k/ctors (typing/env) "VsM.Rule"))
        named (vec (distinct (keep (fn [row] (nth row 1)) typing/rule-table)))]
    (is (= 8 (count rules)))
    (is (= (set rules) (set named)) "every constructor of VsM.Rule is named, and nothing else is")
    (is (= (count typing/rule-table) (count (distinct (map first typing/rule-table)))) "no analyzer name twice")
    (is (every? (fn [row] (and (= 2 (count row)) (string? (nth row 0)))) typing/rule-table))))

(deftest a-name-is-read-however-it-is-spelled
  (is (= "VsM.Rule.fuseMapMap" (typing/rule-of :law/reduce-map)))
  (is (= "VsM.Rule.fuseMapMap" (typing/rule-of "reduce-map")))
  (is (= "VsM.Rule.fuseMapMap" (typing/rule-of ":law/reduce-map")))
  (is (= "VsM.Rule.unbox" (typing/rule-of "typed")))
  (is (nil? (typing/rule-of :law/cursor)))
  (is (nil? (typing/rule-of :law/no-such-law))))

(deftest every-law-of-a-site-is-a-row
  (let [ss (sites)
        known (set (map first typing/rule-table))]
    (is (pos? (count ss)))
    (doseq [d ss]
      (testing (pr-str (select-keys d [:site :ctx :refused]))
        (doseq [law (typing/description-rewrites d)]
          (is (contains? known (name law)) (str law " is not read against VsM.Rule")))))))

(deftest the-verdicts-are-the-models
  (let [env (typing/env)
        c (typing/check-rewrites env (sites))]
    (is (pos? (:rewrites c)))
    (is (= 0 (:no-such-rule c)))
    (is (= (:rewrites c) (+ (:instance-unchecked c) (:no-instance c) (:unmodelled c))))
    (is (= (:rewrites c) (count (:rows c))))
    (println (typing/rewrites-line c)))
  (let [env (typing/env)
        v (fn [nm] (:verdict (nth (:rows (typing/check-rewrites env [nm])) 0)))]
    (testing "the two rules VsM.RuleApplies has a constructor for"
      (is (= :instance-unchecked (v :law/sink-count)))
      (is (= :instance-unchecked (v :law/owned-sink))))
    (testing "the six it has none for: VsM.rewrite_sound says nothing of them"
      (is (= :no-instance (v "typed")))
      (is (= :no-instance (v :law/reduce-map)))
      (is (= :no-instance (v :law/reduce-filter)))
      (is (= :no-instance (v :law/reduce-mapcat)))
      (is (= :no-instance (v :law/reduce-take)))
      (is (= :no-instance (v :law/into-transient))))
    (testing "no rule is named"
      (is (= :unmodelled (v :law/cursor)))
      (is (= :unmodelled (v :law/beta)))
      (is (= :unmodelled (v :law/no-such-law))))))

(deftest a-refused-candidate-names-no-rewrite
  (is (= [] (typing/description-rewrites {:vs/pipeline 1 :site 1 :refused :impure-stage})))
  (is (= 0 (:rewrites (typing/check-rewrites (typing/env) [{:vs/pipeline 1 :site 1 :refused :impure-stage}])))))
