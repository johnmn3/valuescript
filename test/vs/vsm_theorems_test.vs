;; vs-test-timeout: 900
;; gaps: TS-U6.3 TS-U6.4 TS-U6.5 TS-U6.6 TS-U6.7
(ns vsm-theorems-test
  "U6 step 8 (docs/type-system/U6-vsm-model.md §2.5): PLAN §6's five theorem groups over VsM, checked by the .vs
   kernel (vs.vsm.kernel) under `vs`. Each deftest RESTATES its group's statement here, in this file's own words,
   elaborates it with vs.vsm.surface in the checked environment, and requires it to be definitionally equal (k/defeq?)
   to the type of the declaration the kernel accepted — so weakening a statement in src/vs/vsm/theorems.vs turns its
   test red. A group is proved when axioms-of is empty: (admit) closes a goal with sorryAx, which axioms-of reports.
   The Lean 4 re-check of the same terms is vsm_recheck_test.vs (TS-U6.8). Red today: src/vs/vsm/ does not exist;
   while the proofs end in (admit), axioms-of reads #{\"sorryAx\"}."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.vsm.kernel :as k]
            [vs.vsm.surface :as surf]
            [vs.vsm.theorems :as thms]))

;; the binders every run-level group shares
(def run-binders
  '[p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E,
    t VsM.Ty, r VsM.Row, env (List VsM.V), H VsM.Heap,
    hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), he (VsM.EnvTy H env G), hh (VsM.HeapOk H)])

(def statements
  {;; 1. type soundness: never stuck; what is answered has its type
   "VsM.type_sound"
   (list 'forall run-binders
         '(And (forall [c (List Nat), tr (List VsM.Ev)] (Not (Eq (VsM.eval p g h s n env e H) (VsM.Ans.stuck c tr))))
               (forall [o VsM.Out] (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o)) (VsM.OutTy o t r)))))

   ;; 2. ownership soundness: the tally's invariant kept, nothing freed while held, nothing leaked
   "VsM.ownership_sound"
   (list 'forall (into run-binders '[hi (VsM.TallyInv H)])
         '(forall [o VsM.Out]
            (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o))
                (And (VsM.TallyInv (VsM.Out.heap o))
                     (And (VsM.NoFreeWhileHeld (VsM.Out.trace o)) (VsM.Balanced H o))))))

   ;; 2'. an owned value updated in place is not observable
   "VsM.owned_update_unobservable"
   '(forall [p VsM.Prog, G VsM.Ctx, e VsM.E, hp (VsM.ProgOk p), ha (VsM.RuleApplies p G VsM.Rule.reuse e)]
      (VsM.Equiv p G e (VsM.applyRule VsM.Rule.reuse e)))

   ;; 3. rewrite soundness: every rule, where it applies
   "VsM.rewrite_sound"
   '(forall [p VsM.Prog, G VsM.Ctx, q VsM.Rule, e VsM.E, hp (VsM.ProgOk p), ha (VsM.RuleApplies p G q e)]
      (VsM.Equiv p G e (VsM.applyRule q e)))

   ;; 4. cost soundness: for every schedule
   "VsM.cost_sound"
   '(forall [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E,
             t VsM.Ty, r VsM.Row, b VsM.Bound, env (List VsM.V), H VsM.Heap,
             hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), hc (VsM.HasCost p G e b),
             he (VsM.EnvTy H env G), hh (VsM.HeapOk H)]
      (forall [o VsM.Out, v VsM.V]
        (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o))
            (=> (Eq (VsM.Out.r o) (VsM.R.ok v))
                (VsM.Within (VsM.Out.cost o) b s (VsM.sizes H env))))))

   ;; 5. capability safety: every run's trace, finished or not, stays in the grant
   "VsM.capability_safe"
   '(forall [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E,
             t VsM.Ty, r VsM.Row, env (List VsM.V), H VsM.Heap,
             hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), hw (VsM.RowWithin r g),
             he (VsM.EnvTy H env G), hh (VsM.HeapOk H)]
      (VsM.TraceWithin g (VsM.Ans.trace (VsM.eval p g h s n env e H))))})

(defn- check
  "the checked theorem `nm` against this file's statement: answers {:same? <defeq> :axioms <axioms-of>}"
  [nm]
  (let [env (thms/env)
        mine (surf/elab-type env (get statements nm))
        theirs (k/infer env [:const nm []])]
    {:same? (k/defeq? env mine theirs)
     :axioms (k/axioms-of env nm)}))

(defn- proved? [nm]
  (let [{:keys [same? axioms]} (check nm)]
    (is (true? same?) (str nm ": the checked statement is this file's"))
    (is (empty? axioms) (str nm ": axioms " (pr-str axioms)))))

(deftest t1-type-soundness
  (proved? "VsM.type_sound"))

(deftest t2-ownership-soundness
  (proved? "VsM.ownership_sound")
  (proved? "VsM.owned_update_unobservable"))

(deftest t3-rewrite-soundness
  (proved? "VsM.rewrite_sound")
  (testing "the rules PLAN §5-6 names are the rule type's constructors, in order"
    (is (= ["VsM.Rule.unbox" "VsM.Rule.neverBuild" "VsM.Rule.reuse" "VsM.Rule.fuseMapMap" "VsM.Rule.fuseMapFilter"
            "VsM.Rule.fuseCat" "VsM.Rule.fuseTake" "VsM.Rule.intoSink"]
           (vec (take 8 (k/ctors (thms/env) "VsM.Rule")))))))

(deftest t4-cost-soundness
  (proved? "VsM.cost_sound"))

(deftest t5-capability-safety
  (proved? "VsM.capability_safe"))

(deftest every-statement-is-the-theorem-names-list
  ;; nothing stated in vs.vsm.theorems escapes this file's restatement, and nothing restated here is missing there
  (is (= (set (keys statements)) (set (thms/theorem-names)))))
