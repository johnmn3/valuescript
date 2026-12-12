(ns vs.vsm.theorems
  "vs.vsm.theorems — what VsM states and what of it is proved (docs/type-system/U6-vsm-model.md §2.5): PLAN §6's five
   theorem groups, the environment they are checked in, and the trust report `vs prove` prints.

   A theorem is PROVED exactly when the kernel accepted it and `axioms-of` it is empty (§2.2): the prelude declares no
   axiom, and the one way to leave a goal open, the tactic `(admit)`, uses the axiom sorryAx, which axioms-of reports.
   A theorem the environment does not hold is NOT STATED, and is counted as that, never as proved.

   The environment grows by step (§3): the prelude (step 1), the model (steps 3-4), the judgments (step 7,
   vs.vsm.typing), the theorems and their proofs (step 8, `proofs` here). Each proof is a tactic script
   (vs.vsm.tactic) whose term the kernel checks; a lemma is a theorem like any other, and axioms-of a group's theorem
   covers every lemma it uses.

   Every proof is over vs.vsm.typing's HasType as it stands (its `coverage`), by induction on the fuel:
     group 1  VsM.sound_ev: the invariant VsM.Post of what one evaluation answers — never stuck, never a stray recur,
              a value of its type, a throw only where the row throws, a heap that only grew and stays fresh
     group 2  VsM.ownership_sound, and group 5 VsM.capability_safe: VsM.keeps_ev, the relation VsM.Keeps between the
              state an evaluation is given and the state it ends in, whatever it answers (timeout included). No rule
              of HasType yet allocates, holds, drops or calls the host, so Keeps is the heap and the trace unchanged;
              a rule that does widens Keeps to what it does, and proves it, in the commit that adds it
   VsM.owned_update_unobservable, VsM.rewrite_sound and VsM.cost_sound are stated: VsM.RuleApplies and VsM.HasCost
   have no rule yet, so a proof now would be of nothing."
  (:require [vs.vsm.kernel :as k]
            [vs.vsm.surface :as surf]
            [vs.vsm.tactic :as tac]
            [vs.vsm.typing :as typing]))

(def groups
  "PLAN §6's groups, by number, each with the theorems that make it up"
  [{:group 1 :title "type soundness" :theorems ["VsM.type_sound"]}
   {:group 2 :title "ownership soundness" :theorems ["VsM.ownership_sound" "VsM.owned_update_unobservable"]}
   {:group 3 :title "rewrite soundness" :theorems ["VsM.rewrite_sound"]}
   {:group 4 :title "cost soundness" :theorems ["VsM.cost_sound"]}
   {:group 5 :title "capability safety" :theorems ["VsM.capability_safe"]}])

(defn theorem-names
  "the name of every theorem of the five groups"
  []
  (vec (mapcat :theorems groups)))

(def proofs
  "the proofs, in order: VsM.Post, the invariant one evaluation keeps, then the lemmas and the theorems"
  '[;; what one evaluation answers, in a heap that was H: the invariant theorem 1 is proved by
    (def VsM.Post [t VsM.Ty, r VsM.Row, H VsM.Heap, res VsM.Res] Prop
      (match res
        ((ok v s) (And (VsM.ValTy (VsM.S.heap s) v t) (And (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapLe H (VsM.S.heap s)))))
        ((thrown v s) (And (Eq (VsM.Row.throws r) true)
                           (And (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapLe H (VsM.S.heap s)))))
        ((recur vs s) False)
        ((timeout s) True)
        ((noclaim why s) True)
        ((stuck cls s) False)))

    ;; ── heaps only grow ──────────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.HeapLe.refl [H VsM.Heap] (VsM.HeapLe H H)
      (intro l b h) (exact h))
    (theorem VsM.HeapLe.trans [H1 VsM.Heap, H2 VsM.Heap, H3 VsM.Heap, h12 (VsM.HeapLe H1 H2), h23 (VsM.HeapLe H2 H3)]
      (VsM.HeapLe H1 H3)
      (intro l b h) (exact (h23 l b (h12 l b h))))

    (theorem VsM.numOf.mono_long [H VsM.Heap, H2 VsM.Heap, v VsM.V, i Int, hle (VsM.HeapLe H H2),
                                  h (Eq (VsM.numOf H v) (VsM.Num.long i))]
      (Eq (VsM.numOf H2 v) (VsM.Num.long i))
      (cases v
        (vlong [k] (exact h))
        (vdouble [x] (exact h))
        (vref [l]
          (simp VsM.numOf :at h) (simp VsM.numOf)
          (revert h) (generalize (VsM.blkAt H l) ob :eq hob) (intro h)
          (cases ob
            (none (discriminate h))
            (some [b] (rw (hle l b hob)) (exact h)))))
      (all (discriminate h)))
    (theorem VsM.numOf.mono_dbl [H VsM.Heap, H2 VsM.Heap, v VsM.V, x Nat, hle (VsM.HeapLe H H2),
                                 h (Eq (VsM.numOf H v) (VsM.Num.dbl x))]
      (Eq (VsM.numOf H2 v) (VsM.Num.dbl x))
      (cases v
        (vlong [k] (exact h))
        (vdouble [y] (exact h))
        (vref [l]
          (simp VsM.numOf :at h) (simp VsM.numOf)
          (revert h) (generalize (VsM.blkAt H l) ob :eq hob) (intro h)
          (cases ob
            (none (discriminate h))
            (some [b] (rw (hle l b hob)) (exact h)))))
      (all (discriminate h)))

    (theorem VsM.ValTy.mono [H VsM.Heap, H2 VsM.Heap, v VsM.V, t VsM.Ty, hle (VsM.HeapLe H H2), h (VsM.ValTy H v t)]
      (VsM.ValTy H2 v t)
      (cases t
        (tlong (cases h (intro [i hi] (exists i) (exact (VsM.numOf.mono_long H H2 v i hle hi)))))
        (tdouble (cases h (intro [x hx] (exists x) (exact (VsM.numOf.mono_dbl H H2 v x hle hx)))))
        (tboolean (exact h))
        (tchar (exact h))
        (tkeyword (exact h))
        (any (exact True.intro)))
      (all (exfalso) (exact h)))

    (theorem VsM.EnvTy.mono [H VsM.Heap, H2 VsM.Heap, hle (VsM.HeapLe H H2), env (List VsM.V)]
      (forall [G VsM.Ctx] (=> (VsM.EnvTy H env G) (VsM.EnvTy H2 env G)))
      (induction env
        (nil (intro G h) (cases G (nil (exact True.intro)) (cons [b G1] (exfalso) (exact h))))
        (cons [v rest ih] (intro G h)
          (cases G
            (nil (exfalso) (exact h))
            (cons [b G1]
              (cases b
                (mk [t o]
                  (have h2 (And (VsM.ValTy H v t) (VsM.EnvTy H rest G1)) (exact h))
                  (cases h2
                    (intro [hv hr]
                      (exact (And.intro (VsM.ValTy.mono H H2 v t hle hv) (ih G1 hr))))))))))))

    (theorem VsM.EnvTy.lookup [H VsM.Heap, env (List VsM.V)]
      (forall [G VsM.Ctx, i Nat, t VsM.Ty, o VsM.Own]
        (=> (VsM.EnvTy H env G) (Eq (explicit VsM.nth (Prod VsM.Ty VsM.Own) G i) (Option.some (Prod.mk t o)))
            (exists [v VsM.V] (And (Eq (VsM.nth env i) (Option.some v)) (VsM.ValTy H v t)))))
      (induction env
        (nil (intro G i t o he hn)
             (cases G
               (nil (discriminate hn))
               (cons [b G1] (exfalso) (exact he))))
        (cons [v rest ih] (intro G i t o he hn)
          (cases G
            (nil (exfalso) (exact he))
            (cons [b G1]
              (cases b
                (mk [t1 o1]
                  (have h2 (And (VsM.ValTy H v t1) (VsM.EnvTy H rest G1)) (exact he))
                  (cases h2
                    (intro [hv hr]
                      (cases i
                        (zero (injection hn hb) (injection hb ht ho)
                              (exists v) (constructor) (rfl) (rw (<- ht)) (exact hv))
                        (succ [j]
                          (have hx (exists [v2 VsM.V] (And (Eq (VsM.nth rest j) (Option.some v2)) (VsM.ValTy H v2 t)))
                            (exact (ih G1 j t o hr hn)))
                          (cases hx
                            (intro [v2 h3]
                              (cases h3
                                (intro [h4 h5] (exists v2) (constructor) (exact h4) (exact h5))))))))))))))))

    (theorem VsM.LitTy.sound [v VsM.V, t VsM.Ty, h (VsM.LitTy v t), H VsM.Heap] (VsM.ValTy H v t)
      (cases h
        (long [i] (exists i) (rfl))
        (double [x] (exists x) (rfl))
        (bool [b] (exists b) (rfl))
        (char [c] (exists c) (rfl))
        (kw [k] (exists k) (rfl))
        (any [v] (exact True.intro))))

    ;; ── what an evaluation leaves ────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.Post.mono [t VsM.Ty, r VsM.Row, H0 VsM.Heap, H VsM.Heap, res VsM.Res, hle (VsM.HeapLe H0 H),
                            h (VsM.Post t r H res)]
      (VsM.Post t r H0 res)
      (cases res
        (ok [v s]
          (cases h (intro [hv hr]
            (cases hr (intro [hok hl]
              (exact (And.intro hv (And.intro hok (VsM.HeapLe.trans H0 H (VsM.S.heap s) hle hl)))))))))
        (thrown [v s]
          (cases h (intro [hv hr]
            (cases hr (intro [hok hl]
              (exact (And.intro hv (And.intro hok (VsM.HeapLe.trans H0 H (VsM.S.heap s) hle hl)))))))))
        (recur [vs s] (exact h))
        (timeout [s] (exact h))
        (noclaim [why s] (exact h))
        (stuck [cls s] (exact h))))

    (theorem VsM.Post.bind [t1 VsM.Ty, t VsM.Ty, r VsM.Row, H VsM.Heap, res VsM.Res, k (=> VsM.V VsM.S VsM.Res),
                            h (VsM.Post t1 r H res),
                            hk (forall [v VsM.V, s1 VsM.S]
                                 (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                                     (VsM.HeapLe H (VsM.S.heap s1))
                                     (VsM.Post t r H (k v s1))))]
      (VsM.Post t r H (VsM.Res.bind res k))
      (cases res
        (ok [v s] (cases h (intro [hv hr] (cases hr (intro [hok hl] (exact (hk v s hv hok hl)))))))
        (thrown [v s] (exact h))
        (recur [vs s] (exact h))
        (timeout [s] (exact h))
        (noclaim [why s] (exact h))
        (stuck [cls s] (exact h))))

    (theorem VsM.Post.args2
      [ih VsM.EvalFn, env (List VsM.V), a VsM.E, b VsM.E, s VsM.S, ta VsM.Ty, tb VsM.Ty, t VsM.Ty, r VsM.Row,
       k (=> (List VsM.V) VsM.S VsM.Res),
       ha (VsM.Post ta r (VsM.S.heap s) (ih env a s)),
       hb (forall [s1 VsM.S] (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                                  (VsM.Post tb r (VsM.S.heap s1) (ih env b s1)))),
       hk (forall [va VsM.V, vb VsM.V, s2 VsM.S]
            (=> (VsM.ValTy (VsM.S.heap s2) va ta) (VsM.ValTy (VsM.S.heap s2) vb tb)
                (VsM.HeapOk (VsM.S.heap s2)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
                (VsM.Post t r (VsM.S.heap s) (k (List.cons va (List.cons vb List.nil)) s2))))]
      (VsM.Post t r (VsM.S.heap s)
                (VsM.ResL.bind (VsM.evArgs ih env (VsM.Es.econs a (VsM.Es.econs b VsM.Es.enil)) s) k))
      (simp VsM.evArgs VsM.ResL.bind)
      (revert ha) (generalize (ih env a s) ra) (intro ha hb hk)
      (cases ra
        (ok [va s1]
          (cases ha (intro [hva hr] (cases hr (intro [hok1 hle1]
            (simp)
            (have hb1 (VsM.Post tb r (VsM.S.heap s1) (ih env b s1)) (exact (hb s1 hok1 hle1)))
            (revert hb1) (generalize (ih env b s1) rb) (intro hb1)
            (cases rb
              (ok [vb s2]
                (cases hb1 (intro [hvb hr2] (cases hr2 (intro [hok2 hle2]
                  (exact (hk va vb s2 (VsM.ValTy.mono (VsM.S.heap s1) (VsM.S.heap s2) va ta hle2 hva) hvb hok2
                             (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap s2) hle1 hle2))))))))
              (thrown [vb s2]
                (cases hb1 (intro [hth hr2] (cases hr2 (intro [hok2 hle2]
                  (exact (And.intro hth
                           (And.intro hok2
                             (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap s2) hle1 hle2)))))))))
              (recur [vs s2] (exfalso) (exact hb1))
              (timeout [s2] (exact True.intro))
              (noclaim [why s2] (exact True.intro))
              (stuck [cls s2] (exfalso) (exact hb1))))))))
        (thrown [va s1] (exact ha))
        (recur [vs s1] (exfalso) (exact ha))
        (timeout [s1] (exact True.intro))
        (noclaim [why s1] (exact True.intro))
        (stuck [cls s1] (exfalso) (exact ha))))

    ;; ── the ops ──────────────────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.cmp_long [want (=> VsM.Ord Bool), why (List Nat), i Int, j Int, s VsM.S]
      (exists [b Bool] (Eq (VsM.op.cmp want why (VsM.Num.long i) (VsM.Num.long j) s) (VsM.Res.ok (VsM.V.vbool b) s)))
      (simp VsM.op.cmp VsM.Num.ord VsM.Ord.ofInts VsM.retBool)
      (generalize (VsM.Int.lt i j) b1)
      (cases b1
        (false (generalize (VsM.Int.lt j i) b2)
               (cases b2
                 (false (simp) (exists (want VsM.Ord.eq)) (rfl))
                 (true (simp) (exists (want VsM.Ord.gt)) (rfl))))
        (true (simp) (exists (want VsM.Ord.lt)) (rfl))))

    (theorem VsM.num2_cmp [want (=> VsM.Ord Bool), why (List Nat), r VsM.Row, va VsM.V, vb VsM.V, s VsM.S,
                           hva (VsM.IsLong (VsM.S.heap s) va), hvb (VsM.IsLong (VsM.S.heap s) vb),
                           hok (VsM.HeapOk (VsM.S.heap s))]
      (VsM.Post VsM.Ty.tboolean r (VsM.S.heap s)
                (VsM.num2 (List.cons va (List.cons vb List.nil)) s (VsM.op.cmp want why)))
      (cases hva (intro [i hi]
        (cases hvb (intro [j hj]
          (simp VsM.num2 VsM.args2)
          (rw hi) (rw hj)
          (have hc (exists [b Bool] (Eq (VsM.op.cmp want why (VsM.Num.long i) (VsM.Num.long j) s)
                                        (VsM.Res.ok (VsM.V.vbool b) s)))
            (exact (VsM.cmp_long want why i j s)))
          (cases hc (intro [b hb]
            (rw hb)
            (simp VsM.Post VsM.ValTy)
            (constructor)
            (next (exists b) (rfl))
            (next (constructor) (exact hok) (exact (VsM.HeapLe.refl (VsM.S.heap s)))))))))))

    (theorem VsM.OpTy2.sound [p VsM.Prog, ih VsM.EvalFn, op VsM.Op, ta VsM.Ty, tb VsM.Ty, t VsM.Ty, r VsM.Row,
                              ho (VsM.OpTy2 op ta tb t r), va VsM.V, vb VsM.V, s VsM.S,
                              hva (VsM.ValTy (VsM.S.heap s) va ta), hvb (VsM.ValTy (VsM.S.heap s) vb tb),
                              hok (VsM.HeapOk (VsM.S.heap s))]
      (VsM.Post t r (VsM.S.heap s) (VsM.prim p ih op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s op)))
      (cases s
        (mk [H c tr]
          (cases ho
            (lt [r] (exact (VsM.num2_cmp VsM.Ord.isLt "lt" r va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.lt)
                                         hva hvb hok)))
            (le [r] (exact (VsM.num2_cmp VsM.Ord.isLe "le" r va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.le)
                                         hva hvb hok)))
            (gt [r] (exact (VsM.num2_cmp VsM.Ord.isGt "gt" r va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.gt)
                                         hva hvb hok)))
            (ge [r] (exact (VsM.num2_cmp VsM.Ord.isGe "ge" r va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.ge)
                                         hva hvb hok)))
            (numEquals [r] (exact (VsM.num2_cmp VsM.Ord.isEq "num-equals" r va vb
                                                (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.numEquals) hva hvb hok)))))))

    ;; ── the evaluator keeps types: by induction on the fuel ──────────────────────────────────────────────────────────────
    (theorem VsM.sound_ev [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, hp (VsM.ProgOk p), n Nat]
      (forall [G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasType p G e t r) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.Post t r (VsM.S.heap s) (VsM.ev p g h sc n env e s))))
      (induction n
        (zero (intro G e t r env s ht he hh) (exact True.intro))
        (succ [j ih] (intro G e t r env s ht he hh)
          (cases ht
            (lit [G v t r hv]
              (exact (And.intro (VsM.LitTy.sound v t hv (VsM.S.heap s))
                                (And.intro hh (VsM.HeapLe.refl (VsM.S.heap s))))))
            (loc [G i t o r hi]
              (have hl (exists [v VsM.V] (And (Eq (VsM.nth env i) (Option.some v)) (VsM.ValTy (VsM.S.heap s) v t)))
                (exact (VsM.EnvTy.lookup (VsM.S.heap s) env G i t o he hi)))
              (cases hl (intro [v hv2] (cases hv2 (intro [h1 h2]
                (simp VsM.ev VsM.step)
                (rw h1)
                (exact (And.intro h2 (And.intro hh (VsM.HeapLe.refl (VsM.S.heap s))))))))))
            (let1 [G e1 body t1 o1 t r h1 h2]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.Post t r (VsM.S.heap s) (VsM.ev p g h sc j (List.cons v env) body s1))))
                (intro v s1 hv hok hle)
                (exact (VsM.Post.mono t r (VsM.S.heap s) (VsM.S.heap s1)
                          (VsM.ev p g h sc j (List.cons v env) body s1) hle
                          (ih (List.cons (Prod.mk t1 o1) G) body t r (List.cons v env) s1 h2
                              (And.intro hv (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he))
                              hok))))
              (exact (VsM.Post.bind t1 t r (VsM.S.heap s) (VsM.ev p g h sc j env e1 s)
                        (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j (List.cons v env) body s1))
                        (ih G e1 t1 r env s h1 he hh) hk)))
            (if1 [G c a b tc t r hc ha hb]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v tc) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.Post t r (VsM.S.heap s)
                                       (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))))
                (intro v s1 hv hok hle)
                (generalize (VsM.truthy v) tv)
                (cases tv
                  (false (exact (VsM.Post.mono t r (VsM.S.heap s) (VsM.S.heap s1) (VsM.ev p g h sc j env b s1) hle
                                   (ih G b t r env s1 hb
                                       (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok))))
                  (true (exact (VsM.Post.mono t r (VsM.S.heap s) (VsM.S.heap s1) (VsM.ev p g h sc j env a s1) hle
                                  (ih G a t r env s1 ha
                                      (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok))))))
              (exact (VsM.Post.bind tc t r (VsM.S.heap s) (VsM.ev p g h sc j env c s)
                        (fun [v VsM.V, s1 VsM.S]
                          (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))
                        (ih G c tc r env s hc he hh) hk)))
            (seq2 [G a b ta t r ha hb]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v ta) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.Post t r (VsM.S.heap s) (VsM.ev p g h sc j env b s1))))
                (intro v s1 hv hok hle)
                (exact (VsM.Post.mono t r (VsM.S.heap s) (VsM.S.heap s1) (VsM.ev p g h sc j env b s1) hle
                          (ih G b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok))))
              (exact (VsM.Post.bind ta t r (VsM.S.heap s) (VsM.ev p g h sc j env a s)
                        (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j env b s1))
                        (ih G a ta r env s ha he hh) hk)))
            (prim2 [G op a b ta tb t r ho ha hb]
              (have hb2 (forall [s1 VsM.S]
                          (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                              (VsM.Post tb r (VsM.S.heap s1) (VsM.ev p g h sc j env b s1))))
                (intro s1 hok hle)
                (exact (ih G b tb r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (have hk (forall [va VsM.V, vb VsM.V, s2 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s2) va ta) (VsM.ValTy (VsM.S.heap s2) vb tb)
                             (VsM.HeapOk (VsM.S.heap s2)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
                             (VsM.Post t r (VsM.S.heap s)
                                       (VsM.prim p (VsM.ev p g h sc j) op (List.cons va (List.cons vb List.nil))
                                                 (VsM.S.tick s2 op)))))
                (intro va vb s2 hva hvb hok hle)
                (exact (VsM.Post.mono t r (VsM.S.heap s) (VsM.S.heap s2)
                          (VsM.prim p (VsM.ev p g h sc j) op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s2 op))
                          hle
                          (VsM.OpTy2.sound p (VsM.ev p g h sc j) op ta tb t r ho va vb s2 hva hvb hok))))
              (exact (VsM.Post.args2 (VsM.ev p g h sc j) env a b s ta tb t r
                        (fun [vs (List VsM.V), s1 VsM.S] (VsM.prim p (VsM.ev p g h sc j) op vs (VsM.S.tick s1 op)))
                        (ih G a ta r env s ha he hh) hb2 hk)))))))

    ;; ── theorem 1 ────────────────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.type_sound
      [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row,
       env (List VsM.V), H VsM.Heap,
       hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), he (VsM.EnvTy H env G), hh (VsM.HeapOk H)]
      (And (forall [c (List Nat), tr (List VsM.Ev)] (Not (Eq (VsM.eval p g h s n env e H) (VsM.Ans.stuck c tr))))
           (forall [o VsM.Out] (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o)) (VsM.OutTy o t r))))
      (have hpost (VsM.Post t r H (VsM.ev p g h s n env e (VsM.S.mk H VsM.Cost.zero List.nil)))
        (exact (VsM.sound_ev p g h s hp n G e t r env (VsM.S.mk H VsM.Cost.zero List.nil) ht he hh)))
      (simp VsM.eval)
      (revert hpost)
      (generalize (VsM.ev p g h s n env e (VsM.S.mk H VsM.Cost.zero List.nil)) res)
      (intro hpost)
      (cases res
        (ok [v s1]
          (constructor)
          (next (intro c tr heq) (discriminate heq))
          (next (intro o heq) (injection heq ho) (subst ho)
                (cases hpost (intro [hv hr] (exact hv)))))
        (thrown [v s1]
          (constructor)
          (next (intro c tr heq) (discriminate heq))
          (next (intro o heq) (injection heq ho) (subst ho)
                (cases hpost (intro [hth hr] (exact hth)))))
        (recur [vs s1] (exfalso) (exact hpost))
        (timeout [s1]
          (constructor)
          (next (intro c tr heq) (discriminate heq))
          (next (intro o heq) (discriminate heq)))
        (noclaim [why s1]
          (constructor)
          (next (intro c tr heq) (discriminate heq))
          (next (intro o heq) (discriminate heq)))
        (stuck [cls s1] (exfalso) (exact hpost))))

    ;; groups 2 and 5 over HasType as it stands: what one evaluation does to the state it was given
    (def VsM.Res.state [res VsM.Res] VsM.S
      (match res ((ok v s) s) ((thrown v s) s) ((recur vs s) s) ((timeout s) s) ((noclaim why s) s) ((stuck cls s) s)))
    (def VsM.Ext [s0 VsM.S, s VsM.S] Prop
      (And (Eq (VsM.S.heap s) (VsM.S.heap s0)) (Eq (VsM.S.trace s) (VsM.S.trace s0))))
    (def VsM.Keeps [s0 VsM.S, res VsM.Res] Prop (VsM.Ext s0 (VsM.Res.state res)))

    (theorem VsM.Ext.refl [s VsM.S] (VsM.Ext s s) (constructor) (rfl) (rfl))
    (theorem VsM.Ext.trans [s1 VsM.S, s2 VsM.S, s3 VsM.S, h12 (VsM.Ext s1 s2), h23 (VsM.Ext s2 s3)] (VsM.Ext s1 s3)
      (cases h12 (intro [ha hb]
        (cases h23 (intro [hc hd]
          (constructor)
          (next (rw hc) (exact ha))
          (next (rw hd) (exact hb)))))))
    (theorem VsM.tick.ext [s VsM.S, o VsM.Op] (VsM.Ext s (VsM.S.tick s o))
      (cases s (mk [H c tr] (constructor) (rfl) (rfl))))

    (theorem VsM.Keeps.bind [t1 VsM.Ty, r VsM.Row, s0 VsM.S, res VsM.Res, k (=> VsM.V VsM.S VsM.Res),
                             hp (VsM.Post t1 r (VsM.S.heap s0) res), h (VsM.Keeps s0 res),
                             hk (forall [v VsM.V, s1 VsM.S]
                                  (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                                      (VsM.HeapLe (VsM.S.heap s0) (VsM.S.heap s1))
                                      (VsM.Keeps s1 (k v s1))))]
      (VsM.Keeps s0 (VsM.Res.bind res k))
      (cases res
        (ok [v s] (cases hp (intro [hv hr] (cases hr (intro [hok hl]
          (exact (VsM.Ext.trans s0 s (VsM.Res.state (k v s)) h (hk v s hv hok hl))))))))
        (thrown [v s] (exact h))
        (recur [vs s] (exact h))
        (timeout [s] (exact h))
        (noclaim [why s] (exact h))
        (stuck [cls s] (exact h))))

    (theorem VsM.Keeps.args2
      [ih VsM.EvalFn, env (List VsM.V), a VsM.E, b VsM.E, s VsM.S, ta VsM.Ty, tb VsM.Ty, r VsM.Row,
       k (=> (List VsM.V) VsM.S VsM.Res),
       pa (VsM.Post ta r (VsM.S.heap s) (ih env a s)), ka (VsM.Keeps s (ih env a s)),
       hb (forall [s1 VsM.S] (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                                  (VsM.Post tb r (VsM.S.heap s1) (ih env b s1)))),
       kb (forall [s1 VsM.S] (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                                  (VsM.Keeps s1 (ih env b s1)))),
       hk (forall [va VsM.V, vb VsM.V, s2 VsM.S]
            (=> (VsM.ValTy (VsM.S.heap s2) va ta) (VsM.ValTy (VsM.S.heap s2) vb tb)
                (VsM.HeapOk (VsM.S.heap s2)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
                (VsM.Keeps s2 (k (List.cons va (List.cons vb List.nil)) s2))))]
      (VsM.Keeps s (VsM.ResL.bind (VsM.evArgs ih env (VsM.Es.econs a (VsM.Es.econs b VsM.Es.enil)) s) k))
      (simp VsM.evArgs VsM.ResL.bind)
      (revert pa) (generalize (ih env a s) ra) (intro pa ka hb kb hk)
      (cases ra
        (ok [va s1]
          (cases pa (intro [hva hr] (cases hr (intro [hok1 hle1]
            (simp)
            (have hb1 (VsM.Post tb r (VsM.S.heap s1) (ih env b s1)) (exact (hb s1 hok1 hle1)))
            (have kb1 (VsM.Keeps s1 (ih env b s1)) (exact (kb s1 hok1 hle1)))
            (revert hb1) (generalize (ih env b s1) rb) (intro hb1 kb1)
            (cases rb
              (ok [vb s2]
                (cases hb1 (intro [hvb hr2] (cases hr2 (intro [hok2 hle2]
                  (exact (VsM.Ext.trans s s1 (VsM.Res.state (k (List.cons va (List.cons vb List.nil)) s2)) ka
                           (VsM.Ext.trans s1 s2 (VsM.Res.state (k (List.cons va (List.cons vb List.nil)) s2)) kb1
                             (hk va vb s2 (VsM.ValTy.mono (VsM.S.heap s1) (VsM.S.heap s2) va ta hle2 hva) hvb hok2
                                 (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap s2) hle1 hle2))))))))))
              (thrown [vb s2] (exact (VsM.Ext.trans s s1 s2 ka kb1)))
              (recur [vs s2] (exact (VsM.Ext.trans s s1 s2 ka kb1)))
              (timeout [s2] (exact (VsM.Ext.trans s s1 s2 ka kb1)))
              (noclaim [why s2] (exact (VsM.Ext.trans s s1 s2 ka kb1)))
              (stuck [cls s2] (exact (VsM.Ext.trans s s1 s2 ka kb1)))))))))
        (thrown [va s1] (exact ka))
        (recur [vs s1] (exact ka))
        (timeout [s1] (exact ka))
        (noclaim [why s1] (exact ka))
        (stuck [cls s1] (exact ka))))

    (theorem VsM.num2_cmp_keeps [want (=> VsM.Ord Bool), why (List Nat), va VsM.V, vb VsM.V, s VsM.S,
                                 hva (VsM.IsLong (VsM.S.heap s) va), hvb (VsM.IsLong (VsM.S.heap s) vb)]
      (VsM.Keeps s (VsM.num2 (List.cons va (List.cons vb List.nil)) s (VsM.op.cmp want why)))
      (cases hva (intro [i hi]
        (cases hvb (intro [j hj]
          (simp VsM.num2 VsM.args2)
          (rw hi) (rw hj)
          (have hc (exists [b Bool] (Eq (VsM.op.cmp want why (VsM.Num.long i) (VsM.Num.long j) s)
                                        (VsM.Res.ok (VsM.V.vbool b) s)))
            (exact (VsM.cmp_long want why i j s)))
          (cases hc (intro [b hb]
            (rw hb)
            (exact (VsM.Ext.refl s)))))))))

    (theorem VsM.OpTy2.keeps [p VsM.Prog, ih VsM.EvalFn, op VsM.Op, ta VsM.Ty, tb VsM.Ty, t VsM.Ty, r VsM.Row,
                              ho (VsM.OpTy2 op ta tb t r), va VsM.V, vb VsM.V, s VsM.S,
                              hva (VsM.ValTy (VsM.S.heap s) va ta), hvb (VsM.ValTy (VsM.S.heap s) vb tb)]
      (VsM.Keeps s (VsM.prim p ih op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s op)))
      (cases s
        (mk [H c tr]
          (cases ho
            (lt [r] (exact (VsM.num2_cmp_keeps VsM.Ord.isLt "lt" va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.lt) hva hvb)))
            (le [r] (exact (VsM.num2_cmp_keeps VsM.Ord.isLe "le" va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.le) hva hvb)))
            (gt [r] (exact (VsM.num2_cmp_keeps VsM.Ord.isGt "gt" va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.gt) hva hvb)))
            (ge [r] (exact (VsM.num2_cmp_keeps VsM.Ord.isGe "ge" va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.ge) hva hvb)))
            (numEquals [r] (exact (VsM.num2_cmp_keeps VsM.Ord.isEq "num-equals" va vb
                                                      (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.numEquals) hva hvb)))))))

    ;; the evaluator keeps the tally's heap and the trace: by induction on the fuel
    (theorem VsM.keeps_ev [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, hp (VsM.ProgOk p), n Nat]
      (forall [G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasType p G e t r) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.Keeps s (VsM.ev p g h sc n env e s))))
      (induction n
        (zero (intro G e t r env s ht he hh) (exact (VsM.Ext.refl s)))
        (succ [j ih] (intro G e t r env s ht he hh)
          (cases ht
            (lit [G v t r hv] (exact (VsM.Ext.refl s)))
            (loc [G i t o r hi]
              (simp VsM.ev VsM.step)
              (generalize (VsM.nth env i) ov)
              (cases ov (none (exact (VsM.Ext.refl s))) (some [v] (exact (VsM.Ext.refl s)))))
            (let1 [G e1 body t1 o1 t r h1 h2]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.Keeps s1 (VsM.ev p g h sc j (List.cons v env) body s1))))
                (intro v s1 hv hok hle)
                (exact (ih (List.cons (Prod.mk t1 o1) G) body t r (List.cons v env) s1 h2
                           (And.intro hv (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he)) hok)))
              (exact (VsM.Keeps.bind t1 r s (VsM.ev p g h sc j env e1 s)
                        (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j (List.cons v env) body s1))
                        (VsM.sound_ev p g h sc hp j G e1 t1 r env s h1 he hh)
                        (ih G e1 t1 r env s h1 he hh) hk)))
            (if1 [G c a b tc t r hc ha hb]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v tc) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.Keeps s1 (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))))
                (intro v s1 hv hok hle)
                (generalize (VsM.truthy v) tv)
                (cases tv
                  (false (exact (ih G b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
                  (true (exact (ih G a t r env s1 ha (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))))
              (exact (VsM.Keeps.bind tc r s (VsM.ev p g h sc j env c s)
                        (fun [v VsM.V, s1 VsM.S]
                          (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))
                        (VsM.sound_ev p g h sc hp j G c tc r env s hc he hh)
                        (ih G c tc r env s hc he hh) hk)))
            (seq2 [G a b ta t r ha hb]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v ta) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.Keeps s1 (VsM.ev p g h sc j env b s1))))
                (intro v s1 hv hok hle)
                (exact (ih G b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (exact (VsM.Keeps.bind ta r s (VsM.ev p g h sc j env a s)
                        (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j env b s1))
                        (VsM.sound_ev p g h sc hp j G a ta r env s ha he hh)
                        (ih G a ta r env s ha he hh) hk)))
            (prim2 [G op a b ta tb t r ho ha hb]
              (have hb2 (forall [s1 VsM.S]
                          (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                              (VsM.Post tb r (VsM.S.heap s1) (VsM.ev p g h sc j env b s1))))
                (intro s1 hok hle)
                (exact (VsM.sound_ev p g h sc hp j G b tb r env s1 hb
                          (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (have kb2 (forall [s1 VsM.S]
                          (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                              (VsM.Keeps s1 (VsM.ev p g h sc j env b s1))))
                (intro s1 hok hle)
                (exact (ih G b tb r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (have hk (forall [va VsM.V, vb VsM.V, s2 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s2) va ta) (VsM.ValTy (VsM.S.heap s2) vb tb)
                             (VsM.HeapOk (VsM.S.heap s2)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
                             (VsM.Keeps s2 (VsM.prim p (VsM.ev p g h sc j) op (List.cons va (List.cons vb List.nil))
                                                     (VsM.S.tick s2 op)))))
                (intro va vb s2 hva hvb hok hle)
                (exact (VsM.OpTy2.keeps p (VsM.ev p g h sc j) op ta tb t r ho va vb s2 hva hvb)))
              (exact (VsM.Keeps.args2 (VsM.ev p g h sc j) env a b s ta tb r
                        (fun [vs (List VsM.V), s1 VsM.S] (VsM.prim p (VsM.ev p g h sc j) op vs (VsM.S.tick s1 op)))
                        (VsM.sound_ev p g h sc hp j G a ta r env s ha he hh)
                        (ih G a ta r env s ha he hh) hb2 kb2 hk)))))))

    ;; ── theorem 2 ────────────────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.ownership_sound
      [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row,
       env (List VsM.V), H VsM.Heap,
       hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), he (VsM.EnvTy H env G), hh (VsM.HeapOk H), hi (VsM.TallyInv H)]
      (forall [o VsM.Out]
        (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o))
            (And (VsM.TallyInv (VsM.Out.heap o)) (And (VsM.NoFreeWhileHeld (VsM.Out.trace o)) (VsM.Balanced H o)))))
      (have hk (VsM.Keeps (VsM.S.mk H VsM.Cost.zero List.nil) (VsM.ev p g h s n env e (VsM.S.mk H VsM.Cost.zero List.nil)))
        (exact (VsM.keeps_ev p g h s hp n G e t r env (VsM.S.mk H VsM.Cost.zero List.nil) ht he hh)))
      (simp VsM.eval)
      (revert hk)
      (generalize (VsM.ev p g h s n env e (VsM.S.mk H VsM.Cost.zero List.nil)) res)
      (intro hk o heq)
      (cases res
        (ok [v s1]
          (cases s1 (mk [H1 c1 tr1]
            (cases hk (intro [hH htr]
              (simp VsM.S.heap VsM.Res.state :at hH) (simp VsM.S.trace VsM.Res.state :at htr) (subst htr)
              (injection heq ho) (subst ho) (rw hH)
              (constructor)
              (next (exact hi))
              (next (constructor)
                    (next (rfl))
                    (next (intro l c hc hl hn)
                          (have hx (Eq (the (Option VsM.Cell) Option.none) (Option.some c)) (rw (<- hn)) (exact hc))
                          (discriminate hx))))))))
        (thrown [v s1]
          (cases s1 (mk [H1 c1 tr1]
            (cases hk (intro [hH htr]
              (simp VsM.S.heap VsM.Res.state :at hH) (simp VsM.S.trace VsM.Res.state :at htr) (subst htr)
              (injection heq ho) (subst ho) (rw hH)
              (constructor)
              (next (exact hi))
              (next (constructor)
                    (next (rfl))
                    (next (intro l c hc hl hn)
                          (have hx (Eq (the (Option VsM.Cell) Option.none) (Option.some c)) (rw (<- hn)) (exact hc))
                          (discriminate hx))))))))
        (recur [vs s1] (discriminate heq))
        (timeout [s1] (discriminate heq))
        (noclaim [why s1] (discriminate heq))
        (stuck [cls s1] (discriminate heq))))

    ;; ── theorem 5 ────────────────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.capability_safe
      [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row,
       env (List VsM.V), H VsM.Heap,
       hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), hw (VsM.RowWithin r g), he (VsM.EnvTy H env G),
       hh (VsM.HeapOk H)]
      (VsM.TraceWithin g (VsM.Ans.trace (VsM.eval p g h s n env e H)))
      (have hk (VsM.Keeps (VsM.S.mk H VsM.Cost.zero List.nil) (VsM.ev p g h s n env e (VsM.S.mk H VsM.Cost.zero List.nil)))
        (exact (VsM.keeps_ev p g h s hp n G e t r env (VsM.S.mk H VsM.Cost.zero List.nil) ht he hh)))
      (simp VsM.eval)
      (revert hk)
      (generalize (VsM.ev p g h s n env e (VsM.S.mk H VsM.Cost.zero List.nil)) res)
      (intro hk)
      (cases res
        (ok [v s1] (cases s1 (mk [H1 c1 tr1] (cases hk (intro [hH htr] (simp VsM.S.trace VsM.Res.state :at htr) (subst htr) (rfl))))))
        (thrown [v s1] (cases s1 (mk [H1 c1 tr1] (cases hk (intro [hH htr] (simp VsM.S.trace VsM.Res.state :at htr) (subst htr) (rfl))))))
        (recur [vs s1] (cases s1 (mk [H1 c1 tr1] (cases hk (intro [hH htr] (simp VsM.S.trace VsM.Res.state :at htr) (subst htr) (rfl))))))
        (timeout [s1] (cases s1 (mk [H1 c1 tr1] (cases hk (intro [hH htr] (simp VsM.S.trace VsM.Res.state :at htr) (subst htr) (rfl))))))
        (noclaim [why s1] (cases s1 (mk [H1 c1 tr1] (cases hk (intro [hH htr] (simp VsM.S.trace VsM.Res.state :at htr) (subst htr) (rfl))))))
        (stuck [cls s1] (cases s1 (mk [H1 c1 tr1] (cases hk (intro [hH htr] (simp VsM.S.trace VsM.Res.state :at htr) (subst htr) (rfl))))))))

    ;; ── stated (§2.5): each script ends (admit) until its proof lands ──────────────────────────────────────────────────
    (theorem VsM.owned_update_unobservable
      [p VsM.Prog, G VsM.Ctx, e VsM.E, hp (VsM.ProgOk p), ha (VsM.RuleApplies p G VsM.Rule.reuse e)]
      (VsM.Equiv p G e (VsM.applyRule VsM.Rule.reuse e))
      (admit))
    (theorem VsM.rewrite_sound
      [p VsM.Prog, G VsM.Ctx, q VsM.Rule, e VsM.E, hp (VsM.ProgOk p), ha (VsM.RuleApplies p G q e)]
      (VsM.Equiv p G e (VsM.applyRule q e))
      (admit))
    (theorem VsM.cost_sound
      [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, b VsM.Bound,
       env (List VsM.V), H VsM.Heap,
       hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), hc (VsM.HasCost p G e b), he (VsM.EnvTy H env G),
       hh (VsM.HeapOk H)]
      (forall [o VsM.Out]
        (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o))
            (VsM.CostLe (VsM.Out.cost o) (VsM.Bound.at b s (VsM.sizes H env)))))
      (admit))])

(def ^:private cache (atom nil))

(defn env
  "the checked environment: every declaration of it went through vs.vsm.kernel/add-decl. Throws, naming the first
   declaration refused"
  []
  (or @cache
      (reset! cache
              (reduce (fn [env d]
                        (try (surf/run-decl env d {:handlers tac/handlers :open ["VsM"]})
                             (catch :default e
                               (throw (ex-info (str "vs.vsm.theorems: " (surf/decl-name d) ": " (ex-message e))
                                               {:decl (str (surf/decl-name d))})))))
                      (typing/env) proofs))))

(defn status
  "one theorem in env: {:name :stated? :axioms (a sorted vector) :proved?}"
  [env nm]
  (let [d (k/decl env nm)
        stated? (and (some? d) (= :theorem (:kind d)))
        axioms (if stated? (vec (sort (k/axioms-of env nm))) [])]
    {:name nm :stated? stated? :axioms axioms :proved? (and stated? (empty? axioms))}))

(defn report
  "the trust report over env: {:declarations n :groups [{:group :title :theorems [status …] :proved?}]
   :stated n :proved n :groups-proved n :axioms {:other [names]}} — :other is every axiom a stated theorem rests on,
   and the unit's done bar has it empty with every group proved"
  [env]
  (let [gs (mapv (fn [g]
                   (let [ts (mapv (fn [nm] (status env nm)) (:theorems g))]
                     (assoc g :theorems ts :proved? (every? :proved? ts))))
                 groups)
        ts (mapcat :theorems gs)]
    {:declarations (count (k/decl-names env))
     :groups gs
     :stated (count (filter :stated? ts))
     :proved (count (filter :proved? ts))
     :groups-proved (count (filter :proved? gs))
     :axioms {:other (vec (sort (set (mapcat :axioms ts))))}}))
