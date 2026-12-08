;; gaps: EM4-C1 EM4-F1 · constraints: EM4/C1
(ns em4.eve-types-vs-test
  "EM4 C1 — eve's types are VS values: an eve map built by
   eve.map/hash-map answers get, assoc, seq, = and hash as a VS map of the same entries does, through eve's code on
   eve's nodes. Before the flip eve is a library on VS and VS's clojure.core reads an eve type as VS's own typed map
   (count and seq refuse, get answers nil, = is identity: measured 2026-10-19), so the vocabulary here is eve.core's —
   on every host the one an eve value answers; map? of an eve value is the flip's row (VS's map? is then eve's).

   On the committed builder (4fdc2474) it walls before it runs: eve.deftype-proto.macros defines a macro named
   deftype, which analyzer.vs refuses (F1: `reserved name: deftype is a special form; choose another name`, rc 75).
   EM4's held half crosses F1 and the macro evaluator's remainders in source (EM4-held-half-report-2026-10-19.md §1,
   §3: on its scratch builders the expansion got past F1, then past ns-name, to a string's seq, which b3961d0 adds);
   the first builder that carries b3961d0 — landing B's collective bake — reads this file. Over EM4's vehicle tree
   (tools/mktree.sh, eve's type macros expanded on a JVM) its body runs (EM4-REPORT.md §2)."
  (:require [clojure.test :refer [deftest is testing]]
            [eve.core :as e]
            [eve.map :as m]
            [eve.vec :as v]
            [eve.set :as s]
            [eve.list :as l]))

(deftest an-eve-map-answers-as-a-vs-map
  (let [em (m/hash-map :a 1 :b 2) vm {:a 1 :b 2}]
    (is (= 2 (e/count em)))
    (is (= 1 (e/get em :a)))
    (is (= :nf (e/get em :zz :nf)))
    (is (= 3 (e/get (e/assoc em :c 3) :c)))
    (is (= 2 (e/count em)) "assoc made a new version; the old one stands")
    (is (= (set (map vec (seq vm))) (set (map vec (e/seq em)))))
    (is (e/equiv em vm))
    (is (e/equiv vm em))
    (is (= (hash vm) (e/-hash em)))))

(deftest eve-vectors-sets-lists-answer-as-vs-values
  (is (= (hash [1 2 3]) (e/-hash (v/eve-vec [1 2 3]))))
  (is (e/equiv (v/eve-vec [1 2 3]) [1 2 3]))
  (is (= (hash #{1 2 3}) (e/-hash (s/hash-set 1 2 3))))
  (is (e/equiv (s/hash-set 1 2 3) #{1 2 3}))
  (is (= [1 2 3] (vec (e/seq (l/eve-list [1 2 3]))))))
