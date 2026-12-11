;; gaps: TS-U6.3 TS-U6.4 TS-U6.5 TS-U6.6 TS-U6.7 TS-U6.8
;; Runs on the JVM, not under `vs test` (docs/type-system/U6-vsm-model.md §4, §7 Q5): cd src/vsm && clojure -M:test
(ns vsm-theorems-test
    "U6 steps 7-8 (docs/type-system/U6-vsm-model.md §2.5): PLAN §6's five theorem groups over VsM, checked by ansatz's
   kernel and re-checked by Lean 4. Each deftest RESTATES its group's statement here, in this file's own words, and
   closes it with `(exact VsM.<name>)`: the model's theorem must prove exactly this statement (or a stronger one that
   is definitionally the same), so weakening a statement in src/vsm turns its test red. A group is proved when the
   restated theorem's trust report holds no axiom beyond Lean's three (`sorryAx` is how ansatz marks an unproved one:
   ansatz core.clj `sorry` tactic, proof.clj trust-report). Red today: vsm.theorems does not exist; while its proofs
   are `(sorry)` the `:other` axioms read [\"sorryAx\"]."
    (:require [clojure.test :refer [deftest is testing use-fixtures]]
              [clojure.java.shell :as sh]
              [clojure.string :as str]
              [ansatz.core :as a]
              [ansatz.clj-model.proof :as proof]
              [ansatz.export.writer :as w]
              [vsm.model :as m]
              [vsm.theorems :as thms]))

(use-fixtures :once
              (fn [f] (binding [a/*verbose* false] (a/load-init!) (m/install!) (thms/install!) (f))))

;; the binders every run-level group shares
(def run-binders
     '[p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E,
       t VsM.Ty, r VsM.Row, env (List VsM.V), H VsM.Heap,
       hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), he (VsM.EnvTy H env G), hh (VsM.HeapOk H)])

(def statements
     {;; 1. type soundness — never stuck; what is answered has its type
      'VsM.type_sound
      (list 'forall run-binders
            '(And (forall [c String, tr (List VsM.Ev)] (Not (= (VsM.eval p g h s n env e H) (VsM.Ans.stuck c tr))))
                  (forall [o VsM.Out] (=> (= (VsM.eval p g h s n env e H) (VsM.Ans.done o)) (VsM.OutTy o t r)))))

   ;; 2. ownership soundness — the tally's invariant kept, nothing freed while held, nothing leaked
      'VsM.ownership_sound
      (list 'forall (into run-binders '[hi (VsM.TallyInv H)])
            '(forall [o VsM.Out]
                     (=> (= (VsM.eval p g h s n env e H) (VsM.Ans.done o))
                         (And (VsM.TallyInv (VsM.Out.heap o))
                              (And (VsM.NoFreeWhileHeld (VsM.Out.trace o)) (VsM.Balanced H o))))))

   ;; 2'. an owned value updated in place is not observable
      'VsM.owned_update_unobservable
      '(forall [p VsM.Prog, G VsM.Ctx, e VsM.E, hp (VsM.ProgOk p), ha (VsM.RuleApplies p G VsM.Rule.reuse e)]
               (VsM.Equiv p G e (VsM.applyRule VsM.Rule.reuse e)))

   ;; 3. rewrite soundness — every rule, where it applies
      'VsM.rewrite_sound
      '(forall [p VsM.Prog, G VsM.Ctx, q VsM.Rule, e VsM.E, hp (VsM.ProgOk p), ha (VsM.RuleApplies p G q e)]
               (VsM.Equiv p G e (VsM.applyRule q e)))

   ;; 4. cost soundness — for every schedule
      'VsM.cost_sound
      '(forall [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E,
                t VsM.Ty, r VsM.Row, b VsM.Bound, env (List VsM.V), H VsM.Heap,
                hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), hc (VsM.HasCost p G e b),
                he (VsM.EnvTy H env G), hh (VsM.HeapOk H)]
               (forall [o VsM.Out]
                       (=> (= (VsM.eval p g h s n env e H) (VsM.Ans.done o))
                           (VsM.CostLe (VsM.Out.cost o) (VsM.Bound.at b s (VsM.sizes H env))))))

   ;; 5. capability safety — every run's trace, finished or not, stays in the grant
      'VsM.capability_safe
      '(forall [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E,
                t VsM.Ty, r VsM.Row, env (List VsM.V), H VsM.Heap,
                hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), hw (VsM.RowWithin r g),
                he (VsM.EnvTy H env G), hh (VsM.HeapOk H)]
               (VsM.TraceWithin g (VsM.Ans.trace (VsM.eval p g h s n env e H))))})

(defn- restate!
       "prove this file's statement of `thm` by the model's own theorem; answer the trust report's non-standard axioms"
       [thm]
       (let [mine (symbol (str "u6.restated." (name thm)))]
            (binding [a/*verbose* false]
                     (a/prove-theorem mine '[] (get statements thm) [(list 'exact thm)]))
            (:other (:axioms (proof/trust-report mine)))))

(deftest t1-type-soundness
         (is (= [] (restate! 'VsM.type_sound))))

(deftest t2-ownership-soundness
         (is (= [] (restate! 'VsM.ownership_sound)))
         (is (= [] (restate! 'VsM.owned_update_unobservable))))

(deftest t3-rewrite-soundness
         (is (= [] (restate! 'VsM.rewrite_sound)))
         (testing "the rules PLAN §5-6 names are the rule type's constructors"
                  (is (= '[unbox neverBuild reuse fuseMapMap fuseMapFilter fuseCat fuseTake intoSink]
                         (vec (take 8 (thms/rule-constructors)))))))

(deftest t4-cost-soundness
         (is (= [] (restate! 'VsM.cost_sound))))

(deftest t5-capability-safety
         (is (= [] (restate! 'VsM.capability_safe))))

;; ── the Lean 4 re-check (TS-U6.8)
(def closure-file (str (System/getProperty "java.io.tmpdir") "/vsm-closure.ndjson"))

(deftest the-closure-exports-with-standard-axioms-only
         (let [x (w/write-closure! (a/env) (mapv str (keys statements)) closure-file)]
              (is (empty? (remove proof/standard-axioms (:axioms x))) "no sorryAx, no opaque axiom")
              (is (= [] (:non-safe x)) "Lean's replay skips unsafe and partial constants, so none may be in the closure")))

(deftest lean-4-replays-the-closure
  ;; VSM_LEAN_REPLAY: the built vendor/ansatz/tools/lean-replay/.lake/build/bin/lean-replay. Absent, this is red:
  ;; a gate is a plain check (CLAUDE.md, "Gates are plain checks"), never a skip.
         (let [bin (System/getenv "VSM_LEAN_REPLAY")]
              (is (some? bin) "VSM_LEAN_REPLAY names the lean-replay binary")
              (when bin
                    (w/write-closure! (a/env) (mapv str (keys statements)) closure-file)
                    (let [{:keys [exit out]} (sh/sh bin closure-file)]
                         (is (= 0 exit))
                         (is (str/includes? out "Accepted"))))))
