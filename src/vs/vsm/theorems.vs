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
              a value of its type, a throw only where the row throws, a heap that only grew and stays HeapOk. It is
              the first of five walks proved at once (VsM.sound_walk), since a loop reads the others: a body with no
              loop leaves the heap as it was (VsM.Still), a loop's body answers its type or a recur at the binding
              types (VsM.PostB), and one pass of a loop (VsM.walk.c) closes the scope it opened, keeping its scalar
              values into the scope around it (VsM.KeepOut)
     group 2  VsM.ownership_sound, and group 5 VsM.capability_safe: VsM.keeps_ev, the relation VsM.Keeps between the
              state an evaluation is given and the state it ends in, whatever it answers (timeout included). Keeps is
              VsM.Ext, what the two groups need of a run and no more: no cell appears, the tally's invariant holds on
              if it held, and every event the run adds is plain (VsM.Ev.plain: no free, no host call, no eval). From
              the empty trace a plain trace has no free event and calls no host, so NoFreeWhileHeld and TraceWithin
              hold of it (VsM.plain_nfwh, VsM.plain_within); no cell appears, so Balanced has nothing to reach. A loop
              holds what it keeps and adds scope events, all plain, and frees nothing (VsM.KeepOut.ext); no rule of
              HasType yet allocates or frees, and a rule that does widens Ext in the commit that adds it
     group 3  VsM.rewrite_sound, over VsM.RuleApplies as it stands: two rules. Never-build, by VsM.nb.sound: both
              sides evaluate the arguments alike (VsM.evArgs); the source then builds the vector and counts it, the
              target answers the count as a literal, so an answer on either side is the other's (the same outcome, the
              same observed value, the same host calls: building allocates and holds, and neither is a host event),
              and typed arguments leave neither side stuck. The fuel each side needs is named from VsM.ev_mono: an
              evaluation that finished answers the same with more fuel. Reuse, by VsM.ru.sound: both sides evaluate
              the arguments at the same fuel, so no fuel chain is needed; the source conj's onto a new vector, the
              target pushes onto the vector's builder in place and makes a vector of it. Scalar values are plain (a
              scalar, or a reference to a box of one: VsM.ru.Plain), boxes are never rewritten (VsM.ru.BoxLe), so both
              answer a vector observing the items, then x, with no host call
     group 2  VsM.owned_update_unobservable is VsM.rewrite_sound at the reuse rule
   VsM.cost_sound is stated against unit 7's VsM.Bound: a run that returns is VsM.Within its bound (ruled 2026-12-11
   11:05 PM ET). Over HasType and HasCost as they stand (unit 7's R1-R4 over the typed forms) no typed form allocates
   or frees (VsM.ckeeps_ev), and every rule leaves sigma absent, so the run's blocks and live count are 0 and within
   any bound; a typed rule that allocates makes the rules' sums load-bearing, in the commit that adds it."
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

    (theorem VsM.ValTy0.mono [H VsM.Heap, H2 VsM.Heap, v VsM.V, t VsM.Ty, hle (VsM.HeapLe H H2), h (VsM.ValTy0 H v t)]
      (VsM.ValTy0 H2 v t)
      (cases t
        (tlong (cases h (intro [i hi] (exists i) (exact (VsM.numOf.mono_long H H2 v i hle hi)))))
        (tdouble (cases h (intro [x hx] (exists x) (exact (VsM.numOf.mono_dbl H H2 v x hle hx)))))
        (tboolean (exact h))
        (tchar (exact h))
        (tkeyword (exact h))
        (any (exact True.intro)))
      (all (exfalso) (exact h)))
    (theorem VsM.ValTy.mono [H VsM.Heap, H2 VsM.Heap, v VsM.V, t VsM.Ty, hle (VsM.HeapLe H H2), h (VsM.ValTy H v t)]
      (VsM.ValTy H2 v t)
      (cases t
        (tlong (cases h (intro [i hi] (exists i) (exact (VsM.numOf.mono_long H H2 v i hle hi)))))
        (tdouble (cases h (intro [x hx] (exists x) (exact (VsM.numOf.mono_dbl H H2 v x hle hx)))))
        (tboolean (exact h))
        (tchar (exact h))
        (tkeyword (exact h))
        (any (exact True.intro))
        (nilOr [t0] (cases h (inl [hn] (left) (exact hn))
                             (inr [h0] (right) (exact (VsM.ValTy0.mono H H2 v t0 hle h0))))))
      (all (exfalso) (exact h)))
    ;; a value of ValTy0's is one of ValTy's; a non-nil value of nilOr t is one of t's
    (theorem VsM.ValTy0.lift [H VsM.Heap, v VsM.V, t VsM.Ty, h (VsM.ValTy0 H v t)] (VsM.ValTy H v t)
      (cases t (nilOr [t0] (exfalso) (exact h)))
      (all (exact h)))
    (theorem VsM.ValTy.narrow [H VsM.Heap, v VsM.V, t VsM.Ty, h (VsM.ValTy H v (VsM.Ty.nilOr t)),
                               ht (Eq (VsM.truthy v) true)]
      (VsM.ValTy H v t)
      (cases h
        (inl [hn] (rw hn :at ht) (discriminate ht))
        (inr [h0] (exact (VsM.ValTy0.lift H v t h0)))))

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

    ;; a binding replaced by one its value has
    (theorem VsM.EnvTy.set [H VsM.Heap, env (List VsM.V)]
      (forall [G VsM.Ctx, i Nat, v VsM.V, t VsM.Ty, o VsM.Own]
        (=> (VsM.EnvTy H env G) (Eq (VsM.nth env i) (Option.some v)) (VsM.ValTy H v t)
            (VsM.EnvTy H env (VsM.ctxSet G i (Prod.mk t o)))))
      (induction env
        (nil (intro G i v t o he hn hv) (discriminate hn))
        (cons [v1 rest ih] (intro G i v t o he hn hv)
          (cases G
            (nil (exfalso) (exact he))
            (cons [b G1]
              (cases b
                (mk [t1 o1]
                  (have h2 (And (VsM.ValTy H v1 t1) (VsM.EnvTy H rest G1)) (exact he))
                  (cases h2
                    (intro [hv1 hr]
                      (cases i
                        (zero (injection hn hvv) (rw hvv) (exact (And.intro hv hr)))
                        (succ [j] (exact (And.intro hv1 (ih G1 j v t o hr hn hv))))))))))))))

    (theorem VsM.LitTy.sound [v VsM.V, t VsM.Ty, h (VsM.LitTy v t), H VsM.Heap] (VsM.ValTy H v t)
      (cases h
        (long [i] (exists i) (rfl))
        (double [x] (exists x) (rfl))
        (bool [b] (exists b) (rfl))
        (char [c] (exists c) (rfl))
        (kw [k] (exists k) (rfl))
        (any [v] (exact True.intro))
        (vnil [t1] (left) (rfl))))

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
                (VsM.Res.sink (VsM.num2 (List.cons va (List.cons vb List.nil)) s (VsM.op.cmp want why))))
      (cases hva (intro [i hi]
        (cases hvb (intro [j hj]
          (simp VsM.num2 VsM.args2)
          (rw hi) (rw hj)
          (simp VsM.Num.isNum)
          (have hc (exists [b Bool] (Eq (VsM.op.cmp want why (VsM.Num.long i) (VsM.Num.long j) s)
                                        (VsM.Res.ok (VsM.V.vbool b) s)))
            (exact (VsM.cmp_long want why i j s)))
          (cases hc (intro [b hb]
            (rw hb)
            (simp VsM.Res.sink VsM.Post VsM.ValTy VsM.ValTy0)
            (constructor)
            (next (exists b) (rfl))
            (next (constructor) (exact hok) (exact (VsM.HeapLe.refl (VsM.S.heap s)))))))))))

    (theorem VsM.OpTy2.sound [p VsM.Prog, ih VsM.EvalFn, op VsM.Op, ta VsM.Ty, tb VsM.Ty, t VsM.Ty, r VsM.Row,
                              ho (VsM.OpTy2 op ta tb t r), va VsM.V, vb VsM.V, s VsM.S,
                              hva (VsM.ValTy (VsM.S.heap s) va ta), hvb (VsM.ValTy (VsM.S.heap s) vb tb),
                              hok (VsM.HeapOk (VsM.S.heap s))]
      (VsM.Post t r (VsM.S.heap s) (VsM.Res.sink (VsM.prim p ih op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s op))))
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

    ;; ── Nat and cells: small facts the tally and group 3 both read ────────────────────────────────────────────────────
    (theorem VsM.beq_refl [n Nat] (Eq (Nat.beq n n) true)
      (induction n (zero (rfl)) (succ [k ih] (exact ih))))

    (theorem VsM.ru.beq_eq [a Nat] (forall [b Nat] (=> (Eq (Nat.beq a b) true) (Eq a b)))
      (induction a
        (zero (intro b h) (cases b (zero (rfl)) (succ [j] (discriminate h))))
        (succ [k ih] (intro b h)
          (cases b
            (zero (discriminate h))
            (succ [j] (have e (Eq k j) (exact (ih j h))) (rw e) (try (rfl)))))))

    (theorem VsM.ru.ble_beq [a Nat] (forall [b Nat] (=> (Eq (Nat.ble (Nat.succ a) b) true) (Eq (Nat.beq a b) false)))
      (induction a
        (zero (intro b h) (cases b (zero (discriminate h)) (succ [j] (rfl))))
        (succ [k ih] (intro b h)
          (cases b
            (zero (discriminate h))
            (succ [j] (exact (ih j h)))))))

    (theorem VsM.ru.ble_weak [a Nat] (forall [b Nat] (=> (Eq (Nat.ble (Nat.succ a) b) true) (Eq (Nat.ble a b) true)))
      (induction a
        (zero (intro b h) (rfl))
        (succ [k ih] (intro b h)
          (cases b
            (zero (discriminate h))
            (succ [j] (exact (ih j h)))))))

    (theorem VsM.ru.ble_refl [a Nat] (Eq (Nat.ble a a) true)
      (induction a (zero (rfl)) (succ [k ih] (exact ih))))

    (theorem VsM.ru.ble_of_eq [a Nat, b Nat, e (Eq a b)] (Eq (Nat.ble a b) true)
      (rw (<- e)) (exact (VsM.ru.ble_refl a)))

    ;; ── cells ──────────────────────────────────────────────────────────────────────────────────────────────────────────
    (def VsM.ru.cb [o (Option VsM.Cell)] (Option VsM.B) (match o (none Option.none) ((some cell) (Option.some (VsM.Cell.blk cell)))))

    (theorem VsM.ru.setCell_other [cs (List (Prod Nat VsM.Cell))]
      (forall [l Nat, new VsM.Cell, k Nat]
        (=> (Eq (Nat.beq l k) false) (Eq (VsM.cellAt (VsM.setCell cs l new) k) (VsM.cellAt cs k))))
      (induction cs
        (nil (intro l new k h) (rfl))
        (cons [p t ih] (intro l new k h)
          (cases p (mk [key cell]
            (change (Eq (VsM.cellAt (if (Nat.beq key l) (List.cons (Prod.mk key new) t)
                                        (List.cons (Prod.mk key cell) (VsM.setCell t l new))) k)
                        (if (Nat.beq key k) (Option.some cell) (VsM.cellAt t k))))
            (generalize (Nat.beq key l) bl :eq hbl)
            (cases bl
              (true
                (have e (Eq key l) (exact (VsM.ru.beq_eq key l hbl)))
                (change (Eq (if (Nat.beq key k) (Option.some new) (VsM.cellAt t k))
                            (if (Nat.beq key k) (Option.some cell) (VsM.cellAt t k))))
                (rw e) (rw h) (try (rfl)))
              (false
                (change (Eq (if (Nat.beq key k) (Option.some cell) (VsM.cellAt (VsM.setCell t l new) k))
                            (if (Nat.beq key k) (Option.some cell) (VsM.cellAt t k))))
                (generalize (Nat.beq key k) bk)
                (cases bk (true (rfl)) (false (exact (ih l new k h)))))))))))

    (theorem VsM.ru.setCell_same [cs (List (Prod Nat VsM.Cell))]
      (forall [l Nat, new VsM.Cell, c VsM.Cell]
        (=> (Eq (VsM.cellAt cs l) (Option.some c)) (Eq (VsM.cellAt (VsM.setCell cs l new) l) (Option.some new))))
      (induction cs
        (nil (intro l new c h) (discriminate h))
        (cons [p t ih] (intro l new c h)
          (cases p (mk [key cell]
            (change (Eq (VsM.cellAt (if (Nat.beq key l) (List.cons (Prod.mk key new) t)
                                        (List.cons (Prod.mk key cell) (VsM.setCell t l new))) l)
                        (Option.some new)))
            (have h2 (Eq (if (Nat.beq key l) (Option.some cell) (VsM.cellAt t l)) (Option.some c)) (exact h))
            (clear h)
            (revert h2)
            (generalize (Nat.beq key l) bl :eq hbl)
            (intro h2)
            (cases bl
              (true
                (change (Eq (if (Nat.beq key l) (Option.some new) (VsM.cellAt t l)) (Option.some new)))
                (rw hbl) (try (rfl)))
              (false
                (change (Eq (if (Nat.beq key l) (Option.some cell) (VsM.cellAt (VsM.setCell t l new) l)) (Option.some new)))
                (rw hbl)
                (exact (ih l new c h2)))))))))

    ;; ── heaps: setting a cell ────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.ru.blk_set_same [H VsM.Heap, l Nat, cell VsM.Cell, new VsM.Cell, hoc (Eq (VsM.Heap.cell H l) (Option.some cell))]
      (Eq (VsM.blkAt (VsM.Heap.set H l new) l) (Option.some (VsM.Cell.blk new)))
      (cases H (mk [cells next epoch scopes]
        (change (Eq (VsM.ru.cb (VsM.cellAt (VsM.setCell cells l new) l)) (Option.some (VsM.Cell.blk new))))
        (rw (VsM.ru.setCell_same cells l new cell hoc))
        (try (rfl)))))

    (theorem VsM.ru.blk_set_other [H VsM.Heap, l Nat, new VsM.Cell, k Nat, h (Eq (Nat.beq l k) false)]
      (Eq (VsM.blkAt (VsM.Heap.set H l new) k) (VsM.blkAt H k))
      (cases H (mk [cells next epoch scopes]
        (change (Eq (VsM.ru.cb (VsM.cellAt (VsM.setCell cells l new) k)) (VsM.ru.cb (VsM.cellAt cells k))))
        (rw (VsM.ru.setCell_other cells l new k h))
        (try (rfl)))))

    (theorem VsM.ru.next_set [H VsM.Heap, l Nat, new VsM.Cell] (Eq (VsM.Heap.next (VsM.Heap.set H l new)) (VsM.Heap.next H))
      (cases H (mk [cells next epoch scopes] (rfl))))

    (theorem VsM.ru.blk_with [c VsM.Cell, n Nat, st VsM.St] (Eq (VsM.Cell.blk (VsM.Cell.with c n st)) (VsM.Cell.blk c))
      (cases c (mk [b0 c0 h0 st0 k0] (rfl))))

    (theorem VsM.ru.blk_withBlk [c VsM.Cell, b VsM.B] (Eq (VsM.Cell.blk (VsM.Cell.withBlk c b)) b)
      (cases c (mk [b0 c0 h0 st0 k0] (rfl))))

    (theorem VsM.ru.cell_of_blk [H VsM.Heap, l Nat, b VsM.B, h (Eq (VsM.blkAt H l) (Option.some b))]
      (exists [cell VsM.Cell] (And (Eq (VsM.Heap.cell H l) (Option.some cell)) (Eq (VsM.Cell.blk cell) b)))
      (have h2 (Eq (VsM.ru.cb (VsM.Heap.cell H l)) (Option.some b)) (exact h))
      (clear h)
      (revert h2)
      (generalize (VsM.Heap.cell H l) oc)
      (intro h2)
      (cases oc
        (none (discriminate h2))
        (some [cell] (injection h2 e) (exists cell) (constructor) (rfl) (exact e))))

    ;; two heaps with the same blocks and the same next location
    (def VsM.ru.Same [H VsM.Heap, H2 VsM.Heap] Prop
      (And (forall [k Nat] (Eq (VsM.blkAt H2 k) (VsM.blkAt H k))) (Eq (VsM.Heap.next H2) (VsM.Heap.next H))))

    (theorem VsM.ru.Same.refl [H VsM.Heap] (VsM.ru.Same H H)
      (constructor) (next (intro k) (rfl)) (rfl))

    (theorem VsM.ru.Same.trans [A VsM.Heap, B VsM.Heap, C VsM.Heap, hab (VsM.ru.Same A B), hbc (VsM.ru.Same B C)]
      (VsM.ru.Same A C)
      (cases hab (intro [ha1 ha2]
        (cases hbc (intro [hb1 hb2]
          (constructor)
          (next (intro k) (rw (hb1 k)) (exact (ha1 k)))
          (rw hb2) (exact ha2))))))

    (theorem VsM.ru.Same.blk [H VsM.Heap, H2 VsM.Heap, hs (VsM.ru.Same H H2), k Nat] (Eq (VsM.blkAt H2 k) (VsM.blkAt H k))
      (cases hs (intro [h1 h2] (exact (h1 k)))))

    (theorem VsM.ru.Same.le [H VsM.Heap, H2 VsM.Heap, hs (VsM.ru.Same H H2)] (VsM.HeapLe H H2)
      (cases hs (intro [h1 h2] (intro l b h) (rw (h1 l)) (exact h))))

    (theorem VsM.ru.Same.fresh [H VsM.Heap, H2 VsM.Heap, hs (VsM.ru.Same H H2), hok (VsM.Fresh H)] (VsM.Fresh H2)
      (cases hs (intro [h1 h2] (intro l hl) (rw (h1 l)) (rw h2 :at hl) (exact (hok l hl)))))

    (theorem VsM.ru.set_keep_at [H VsM.Heap, l Nat, cell VsM.Cell, new VsM.Cell, k Nat,
                                 hoc (Eq (VsM.Heap.cell H l) (Option.some cell)), hb (Eq (VsM.Cell.blk new) (VsM.Cell.blk cell))]
      (forall [bq Bool] (=> (Eq (Nat.beq l k) bq) (Eq (VsM.blkAt (VsM.Heap.set H l new) k) (VsM.blkAt H k))))
      (intro bq hbq)
      (cases bq
        (true
          (have e (Eq l k) (exact (VsM.ru.beq_eq l k hbq)))
          (rw (<- e))
          (rw (VsM.ru.blk_set_same H l cell new hoc))
          (rw hb)
          (change (Eq (Option.some (VsM.Cell.blk cell)) (VsM.ru.cb (VsM.Heap.cell H l))))
          (rw hoc) (try (rfl)))
        (false (exact (VsM.ru.blk_set_other H l new k hbq)))))

    (theorem VsM.ru.Same.set [H VsM.Heap, l Nat, cell VsM.Cell, new VsM.Cell,
                              hoc (Eq (VsM.Heap.cell H l) (Option.some cell)), hb (Eq (VsM.Cell.blk new) (VsM.Cell.blk cell))]
      (VsM.ru.Same H (VsM.Heap.set H l new))
      (constructor)
      (next (intro k)
            (have hrf (Eq (Nat.beq l k) (Nat.beq l k)) (rfl))
            (exact (VsM.ru.set_keep_at H l cell new k hoc hb (Nat.beq l k) hrf)))
      (exact (VsM.ru.next_set H l new)))

    (theorem VsM.ru.Same.hold [s VsM.S, l Nat] (VsM.ru.Same (VsM.S.heap s) (VsM.S.heap (VsM.hold s l)))
      (cases s (mk [H c tr]
        (simp VsM.hold)
        (generalize (VsM.Heap.cell H l) oc :eq hoc)
        (cases oc
          (none (exact (VsM.ru.Same.refl H)))
          (some [cell]
            (exact (VsM.ru.Same.set H l cell (VsM.Cell.with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live) hoc
                                    (VsM.ru.blk_with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live))))))))

    (theorem VsM.ru.Same.fold [ls (List Nat)]
      (forall [s VsM.S] (VsM.ru.Same (VsM.S.heap s) (VsM.S.heap (VsM.foldS VsM.hold ls s))))
      (induction ls
        (nil (intro s) (exact (VsM.ru.Same.refl (VsM.S.heap s))))
        (cons [l t ih] (intro s)
          (exact (VsM.ru.Same.trans (VsM.S.heap s) (VsM.S.heap (VsM.hold s l)) (VsM.S.heap (VsM.foldS VsM.hold t (VsM.hold s l)))
                   (VsM.ru.Same.hold s l) (ih (VsM.hold s l)))))))

    ;; ── a scalar's value: a scalar, or a reference to a box of one ───────────────────────────────────────────────────────
    (def VsM.ru.scal [v VsM.V] (Option VsM.D)
      (match v
        (vnil (Option.some VsM.D.dnil))
        ((vbool b) (Option.some (VsM.D.dbool b)))
        ((vlong i) (Option.some (VsM.D.dlong i)))
        ((vdouble bits) (Option.some (VsM.D.ddouble bits)))
        ((vchar c) (Option.some (VsM.D.dchar c)))
        ((vkw x) (Option.some (VsM.D.dkw x)))
        ((vsym x) (Option.some (VsM.D.dsym x)))
        ((vref l) Option.none)))

    (def VsM.ru.Plain [H VsM.Heap, v VsM.V, d VsM.D] Prop
      (match v
        ((vref l) (exists [u VsM.V] (And (Eq (VsM.blkAt H l) (Option.some (VsM.B.bbox u))) (Eq (VsM.ru.scal u) (Option.some d)))))
        (_ (Eq (VsM.ru.scal v) (Option.some d)))))

    ;; a value of a scalar type is plain
    (theorem VsM.ru.numB_long [b VsM.B, i Int, h (Eq (VsM.numOfB b) (VsM.Num.long i))] (Eq b (VsM.B.bbox (VsM.V.vlong i)))
      (cases b
        (bbox [u]
          (cases u
            (vlong [k] (injection h e) (rw e) (try (rfl)))
            (vkw [y] (discriminate h))
            (vsym [y] (discriminate h)))
          (all (discriminate h)))
        (bexact [kd nn dd]
          (cases kd
            (zero (discriminate h))
            (succ [j] (cases j (zero (discriminate h)) (succ [q] (discriminate h)))))))
      (all (discriminate h)))

    (theorem VsM.ru.numB_dbl [b VsM.B, x Nat, h (Eq (VsM.numOfB b) (VsM.Num.dbl x))] (Eq b (VsM.B.bbox (VsM.V.vdouble x)))
      (cases b
        (bbox [u]
          (cases u
            (vdouble [k] (injection h e) (rw e) (try (rfl)))
            (vkw [y] (discriminate h))
            (vsym [y] (discriminate h)))
          (all (discriminate h)))
        (bexact [kd nn dd]
          (cases kd
            (zero (discriminate h))
            (succ [j] (cases j (zero (discriminate h)) (succ [q] (discriminate h)))))))
      (all (discriminate h)))

    (def VsM.ru.numRef [o (Option VsM.B)] VsM.Num (match o (none VsM.Num.nan) ((some b) (VsM.numOfB b))))

    (theorem VsM.ru.long_plain [H VsM.Heap, v VsM.V, i Int, hi (Eq (VsM.numOf H v) (VsM.Num.long i))]
      (exists [d VsM.D] (VsM.ru.Plain H v d))
      (cases v
        (vlong [k] (exists (VsM.D.dlong k)) (rfl))
        (vref [l]
          (have hi2 (Eq (VsM.ru.numRef (VsM.blkAt H l)) (VsM.Num.long i)) (exact hi))
          (clear hi)
          (revert hi2)
          (generalize (VsM.blkAt H l) ob :eq hob)
          (intro hi2)
          (cases ob
            (none (discriminate hi2))
            (some [b]
              (have e (Eq b (VsM.B.bbox (VsM.V.vlong i))) (exact (VsM.ru.numB_long b i hi2)))
              (rw e :at hob)
              (exists (VsM.D.dlong i)) (exists (VsM.V.vlong i))
              (constructor) (next (exact hob)) (rfl))))
        (vkw [y] (discriminate hi))
        (vsym [y] (discriminate hi)))
      (all (discriminate hi)))

    (theorem VsM.ru.dbl_plain [H VsM.Heap, v VsM.V, x Nat, hx (Eq (VsM.numOf H v) (VsM.Num.dbl x))]
      (exists [d VsM.D] (VsM.ru.Plain H v d))
      (cases v
        (vdouble [k] (exists (VsM.D.ddouble k)) (rfl))
        (vref [l]
          (have hx2 (Eq (VsM.ru.numRef (VsM.blkAt H l)) (VsM.Num.dbl x)) (exact hx))
          (clear hx)
          (revert hx2)
          (generalize (VsM.blkAt H l) ob :eq hob)
          (intro hx2)
          (cases ob
            (none (discriminate hx2))
            (some [b]
              (have e (Eq b (VsM.B.bbox (VsM.V.vdouble x))) (exact (VsM.ru.numB_dbl b x hx2)))
              (rw e :at hob)
              (exists (VsM.D.ddouble x)) (exists (VsM.V.vdouble x))
              (constructor) (next (exact hob)) (rfl))))
        (vkw [y] (discriminate hx))
        (vsym [y] (discriminate hx)))
      (all (discriminate hx)))

    (theorem VsM.ru.scalar_plain [H VsM.Heap, v VsM.V, t VsM.Ty, hv (VsM.ValTy H v t), ht (Eq (VsM.Ty.scalar t) true)]
      (exists [d VsM.D] (VsM.ru.Plain H v d))
      (cases t
        (tlong (cases hv (intro [i hi] (exact (VsM.ru.long_plain H v i hi)))))
        (tdouble (cases hv (intro [y hy] (exact (VsM.ru.dbl_plain H v y hy)))))
        (tboolean (cases hv (intro [b hb] (rw hb) (exists (VsM.D.dbool b)) (rfl))))
        (tchar (cases hv (intro [c hc] (rw hc) (exists (VsM.D.dchar c)) (rfl))))
        (tkeyword (cases hv (intro [k hk] (rw hk) (exists (VsM.D.dkw k)) (rfl)))))
      (all (discriminate ht)))

    ;; ── the tally, one location at a time: a keep of a childless cell, the flush with nothing to free ────────────────
    ;; Bool's and, both ways
    (theorem VsM.and_true [a Bool, b Bool, h (Eq (VsM.and a b) true)] (And (Eq a true) (Eq b true))
      (cases a (false (discriminate h)) (true (constructor) (next (rfl)) (next (exact h)))))
    (theorem VsM.true_and [a Bool, b Bool, ha (Eq a true), hb (Eq b true)] (Eq (VsM.and a b) true)
      (rw ha) (exact hb))
    (theorem VsM.zero_add [n Nat] (Eq (Nat.add 0 n) n)
      (induction n
        (zero (rfl))
        (succ [k ih] (change (Eq (Nat.succ (Nat.add 0 k)) (Nat.succ k))) (rw ih))))

    (theorem VsM.succ_add [a Nat, b Nat] (Eq (Nat.add (Nat.succ a) b) (Nat.succ (Nat.add a b)))
      (induction b
        (zero (rfl))
        (succ [k ih] (change (Eq (Nat.succ (Nat.add (Nat.succ a) k)) (Nat.succ (Nat.succ (Nat.add a k))))) (rw ih))))

    ;; a childless cell counts nothing, whatever its state
    (theorem VsM.heldBy_cons_nochild [k Nat, cell VsM.Cell, t (List (Prod Nat VsM.Cell)), m Nat]
      (=> (Eq (VsM.children (VsM.Cell.blk cell)) (the (List Nat) List.nil))
          (Eq (VsM.heldBy (List.cons (Prod.mk k cell) t) m) (VsM.heldBy t m)))
      (intro hc)
      (cases cell (mk [b cls hs st kp]
        (have hb (Eq (VsM.children b) (the (List Nat) List.nil)) (exact hc))
        (cases st
          (live (change (Eq (Nat.add (VsM.countIn (VsM.children b) m) (VsM.heldBy t m)) (VsM.heldBy t m)))
                (rw hb) (exact (VsM.zero_add (VsM.heldBy t m))))
          (queued [ep] (change (Eq (Nat.add (VsM.countIn (VsM.children b) m) (VsM.heldBy t m)) (VsM.heldBy t m)))
                (rw hb) (exact (VsM.zero_add (VsM.heldBy t m))))
          (freed (rfl))))))

    (theorem VsM.heldBy_cons_congr [p (Prod Nat VsM.Cell), X (List (Prod Nat VsM.Cell)), Y (List (Prod Nat VsM.Cell)),
                                    m Nat]
      (=> (Eq (VsM.heldBy X m) (VsM.heldBy Y m))
          (Eq (VsM.heldBy (List.cons p X) m) (VsM.heldBy (List.cons p Y) m)))
      (intro hxy)
      (cases p (mk [k cell]
        (cases cell (mk [b cls hs st kp]
          (cases st
            (live (change (Eq (Nat.add (VsM.countIn (VsM.children b) m) (VsM.heldBy X m))
                              (Nat.add (VsM.countIn (VsM.children b) m) (VsM.heldBy Y m))))
                  (rw hxy))
            (queued [ep] (change (Eq (Nat.add (VsM.countIn (VsM.children b) m) (VsM.heldBy X m))
                                     (Nat.add (VsM.countIn (VsM.children b) m) (VsM.heldBy Y m))))
                  (rw hxy))
            (freed (change (Eq (VsM.heldBy X m) (VsM.heldBy Y m))) (exact hxy))))))))

    ;; replacing a childless cell by a childless cell changes no count
    (theorem VsM.heldBy_setCell_nochild [cs (List (Prod Nat VsM.Cell))]
      (forall [l Nat, c VsM.Cell, old VsM.Cell, m Nat]
        (=> (Eq (VsM.cellAt cs l) (Option.some old))
            (=> (Eq (VsM.children (VsM.Cell.blk old)) (the (List Nat) List.nil))
                (=> (Eq (VsM.children (VsM.Cell.blk c)) (the (List Nat) List.nil))
                    (Eq (VsM.heldBy (VsM.setCell cs l c) m) (VsM.heldBy cs m))))))
      (induction cs
        (nil (intro l c old m h ho hc) (discriminate h))
        (cons [p t ih] (intro l c old m h ho hc)
          (cases p (mk [k cell]
            (change (Eq (VsM.heldBy (if (Nat.beq k l) (List.cons (Prod.mk k c) t)
                                        (List.cons (Prod.mk k cell) (VsM.setCell t l c))) m)
                        (VsM.heldBy (List.cons (Prod.mk k cell) t) m)))
            (have h1 (Eq (if (Nat.beq k l) (Option.some cell) (VsM.cellAt t l)) (Option.some old)) (exact h))
            (generalize (Nat.beq k l) bk :eq hk)
            (cases bk
              (false
                (rw hk :at h1)
                (have h2 (Eq (VsM.cellAt t l) (Option.some old)) (exact h1))
                (exact (VsM.heldBy_cons_congr (Prod.mk k cell) (VsM.setCell t l c) t m (ih l c old m h2 ho hc))))
              (true
                (rw hk :at h1)
                (have h3 (Eq (the (Option VsM.Cell) (Option.some cell)) (Option.some old)) (exact h1))
                (injection h3 hco)
                (have hcell (Eq (VsM.children (VsM.Cell.blk cell)) (the (List Nat) List.nil)) (rw hco) (exact ho))
                (change (Eq (VsM.heldBy (List.cons (Prod.mk k c) t) m) (VsM.heldBy (List.cons (Prod.mk k cell) t) m)))
                (rw (VsM.heldBy_cons_nochild k c t m hc))
                (rw (VsM.heldBy_cons_nochild k cell t m hcell)))))))))

    (theorem VsM.countIn_cons_ne [x Nat, t (List Nat), m Nat]
      (=> (Eq (Nat.beq x m) false) (Eq (VsM.countIn (List.cons x t) m) (VsM.countIn t m)))
      (intro h)
      (change (Eq (if (Nat.beq x m) (Nat.succ (VsM.countIn t m)) (VsM.countIn t m)) (VsM.countIn t m)))
      (rw h) (rfl))

    (theorem VsM.countIn_cons_eq [x Nat, t (List Nat), m Nat]
      (=> (Eq (Nat.beq x m) true) (Eq (VsM.countIn (List.cons x t) m) (Nat.succ (VsM.countIn t m))))
      (intro h)
      (change (Eq (if (Nat.beq x m) (Nat.succ (VsM.countIn t m)) (VsM.countIn t m)) (Nat.succ (VsM.countIn t m))))
      (rw h) (rfl))

    ;; a keep pushed on the innermost scope: one more count at its location, none elsewhere
    (theorem VsM.keptBy_push_ne [lg (List Nat), ks (List Nat), rest (List VsM.Scope), l Nat, m Nat]
      (=> (Eq (Nat.beq l m) false)
          (Eq (VsM.keptBy (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest) m)
              (VsM.keptBy (List.cons (VsM.Scope.mk lg ks) rest) m)))
      (intro h)
      (change (Eq (Nat.add (VsM.countIn (List.cons l ks) m) (VsM.keptBy rest m))
                  (Nat.add (VsM.countIn ks m) (VsM.keptBy rest m))))
      (rw (VsM.countIn_cons_ne l ks m h)))

    (theorem VsM.keptBy_push_eq [lg (List Nat), ks (List Nat), rest (List VsM.Scope), l Nat, m Nat]
      (=> (Eq (Nat.beq l m) true)
          (Eq (VsM.keptBy (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest) m)
              (Nat.succ (VsM.keptBy (List.cons (VsM.Scope.mk lg ks) rest) m))))
      (intro h)
      (change (Eq (Nat.add (VsM.countIn (List.cons l ks) m) (VsM.keptBy rest m))
                  (Nat.succ (Nat.add (VsM.countIn ks m) (VsM.keptBy rest m)))))
      (rw (VsM.countIn_cons_eq l ks m h))
      (exact (VsM.succ_add (VsM.countIn ks m) (VsM.keptBy rest m))))

    ;; TallyInv one location at a time
    (def VsM.TallyAt [H VsM.Heap, l Nat, c VsM.Cell] Prop
      (the Prop
           (match (VsM.Cell.st c)
             (live (Eq (VsM.Cell.holders c) (VsM.counted H l)))
             ((queued ep) (And (Eq (VsM.Cell.holders c) 0) (Eq (VsM.counted H l) 0)))
             (freed (Eq (VsM.counted H l) 0)))))

    ;; a location's clause holds in any heap that counts it the same
    (theorem VsM.TallyAt.transfer [H VsM.Heap, H2 VsM.Heap, l Nat, c VsM.Cell]
      (=> (VsM.TallyAt H l c) (Eq (VsM.counted H2 l) (VsM.counted H l)) (VsM.TallyAt H2 l c))
      (intro ha he)
      (cases c (mk [b cls hs st kp]
        (cases st
          (live (change (Eq hs (VsM.counted H2 l))) (rw he) (exact ha))
          (queued [ep] (change (And (Eq hs 0) (Eq (VsM.counted H2 l) 0))) (rw he) (exact ha))
          (freed (change (Eq (VsM.counted H2 l) 0)) (rw he) (exact ha))))))

    (theorem VsM.bool_cases [b Bool] (Or (Eq b true) (Eq b false))
      (cases b (false (right) (rfl)) (true (left) (rfl))))

    ;; one holder more, counted once more: the clause holds of the live cell with one more holder
    (theorem VsM.TallyAt.bump [H VsM.Heap, H2 VsM.Heap, l Nat, c VsM.Cell]
      (=> (VsM.TallyAt H l c) (VsM.FreedZeroAt c) (Eq (VsM.counted H2 l) (Nat.succ (VsM.counted H l)))
          (VsM.TallyAt H2 l (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live)))
      (intro ha hz he)
      (cases c (mk [b cls hs st kp]
        (change (Eq (Nat.succ hs) (VsM.counted H2 l)))
        (rw he)
        (cases st
          (live (have h1 (Eq hs (VsM.counted H l)) (exact ha)) (rw h1))
          (queued [e] (cases ha (intro [h1 h2] (have h3 (Eq hs 0) (exact h1)) (rw h3) (rw h2))))
          (freed (have h2 (Eq (VsM.counted H l) 0) (exact ha)) (have h1 (Eq hs 0) (exact hz)) (rw h1) (rw h2))))))

    ;; a keep under an open scope (a hold, and the location on the innermost scope's keeps) of a childless cell keeps
    ;; the tally, when a freed cell has no holders
    (theorem VsM.tally_keepPush
      [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, lg (List Nat), ks (List Nat), rest (List VsM.Scope), l Nat,
       old VsM.Cell]
      (=> (Eq (VsM.cellAt cs l) (Option.some old))
          (Eq (VsM.children (VsM.Cell.blk old)) (the (List Nat) List.nil))
          (VsM.TallyInv (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)))
          (VsM.FreedZero (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)))
          (VsM.TallyInv (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) nx ep (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest))))
      (intro hc hn hi hz m c1 hm)
      (have hn1 (Eq (VsM.children (VsM.Cell.blk (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live))) (the (List Nat) List.nil))
        (cases old (mk [b cls hs st kp] (exact hn))))
      (have hbc (Or (Eq (Nat.beq l m) true) (Eq (Nat.beq l m) false)) (exact (VsM.bool_cases (Nat.beq l m))))
      (cases hbc
        (inl [hb]
          (have he (Eq l m) (exact (VsM.ru.beq_eq l m hb)))
          (rw (<- he) :at hm)
          (rw (<- he))
          (have hm2 (Eq (VsM.cellAt (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) l) (Option.some c1)) (exact hm))
          (rw (VsM.ru.setCell_same cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live) old hc) :at hm2)
          (injection hm2 hc1)
          (rw (<- hc1))
          (have hcnt (Eq (VsM.counted (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) nx ep (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest)) l) (Nat.succ (VsM.counted (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) l)))
            (change (Eq (Nat.add (VsM.heldBy (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) l)
                                 (VsM.keptBy (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest) l))
                        (Nat.succ (Nat.add (VsM.heldBy cs l) (VsM.keptBy (List.cons (VsM.Scope.mk lg ks) rest) l)))))
            (rw (VsM.heldBy_setCell_nochild cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live) old l hc hn hn1))
            (rw (VsM.keptBy_push_eq lg ks rest l l (VsM.beq_refl l)))
            (rfl))
          (exact (VsM.TallyAt.bump (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) nx ep (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest)) l old (hi l old hc) (hz l old hc) hcnt)))
        (inr [hb]
          (have hm2 (Eq (VsM.cellAt (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) m) (Option.some c1)) (exact hm))
          (rw (VsM.ru.setCell_other cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live) m hb) :at hm2)
          (have hcm (Eq (VsM.counted (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) nx ep (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest)) m) (VsM.counted (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) m))
            (change (Eq (Nat.add (VsM.heldBy (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) m)
                                 (VsM.keptBy (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest) m))
                        (Nat.add (VsM.heldBy cs m) (VsM.keptBy (List.cons (VsM.Scope.mk lg ks) rest) m))))
            (rw (VsM.heldBy_setCell_nochild cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live) old m hc hn hn1))
            (rw (VsM.keptBy_push_ne lg ks rest l m hb)))
          (exact (VsM.TallyAt.transfer (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with old (Nat.succ (VsM.Cell.holders old)) VsM.St.live)) nx ep (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest)) m c1 (hi m c1 hm2) hcm)))))

    ;; a keep with no scope open (the run keeps it): the clause holds of the kept cell, counted the same
    (theorem VsM.TallyAt.keep [H VsM.Heap, H2 VsM.Heap, l Nat, c VsM.Cell]
      (=> (VsM.TallyAt H l c) (VsM.FreedZeroAt c) (Eq (VsM.counted H2 l) (VsM.counted H l))
          (VsM.TallyAt H2 l (VsM.Cell.keep c)))
      (intro ha hz he)
      (cases c (mk [b cls hs st kp]
        (change (Eq hs (VsM.counted H2 l)))
        (rw he)
        (cases st
          (live (exact ha))
          (queued [e] (cases ha (intro [h1 h2] (have h3 (Eq hs 0) (exact h1)) (rw h3) (rw h2))))
          (freed (have h2 (Eq (VsM.counted H l) 0) (exact ha)) (have h1 (Eq hs 0) (exact hz)) (rw h1) (rw h2))))))

    (theorem VsM.tally_markKept
      [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope), l Nat, old VsM.Cell]
      (=> (Eq (VsM.cellAt cs l) (Option.some old))
          (Eq (VsM.children (VsM.Cell.blk old)) (the (List Nat) List.nil))
          (VsM.TallyInv (VsM.Heap.mk cs nx ep scs))
          (VsM.FreedZero (VsM.Heap.mk cs nx ep scs))
          (VsM.TallyInv (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep old)) nx ep scs)))
      (intro hc hn hi hz m c1 hm)
      (have hn1 (Eq (VsM.children (VsM.Cell.blk (VsM.Cell.keep old))) (the (List Nat) List.nil))
        (cases old (mk [b cls hs st kp] (exact hn))))
      (have hbc (Or (Eq (Nat.beq l m) true) (Eq (Nat.beq l m) false)) (exact (VsM.bool_cases (Nat.beq l m))))
      (cases hbc
        (inl [hb]
          (have he (Eq l m) (exact (VsM.ru.beq_eq l m hb)))
          (rw (<- he) :at hm)
          (rw (<- he))
          (have hm2 (Eq (VsM.cellAt (VsM.setCell cs l (VsM.Cell.keep old)) l) (Option.some c1)) (exact hm))
          (rw (VsM.ru.setCell_same cs l (VsM.Cell.keep old) old hc) :at hm2)
          (injection hm2 hc1)
          (rw (<- hc1))
          (have hcnt (Eq (VsM.counted (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep old)) nx ep scs) l) (VsM.counted (VsM.Heap.mk cs nx ep scs) l))
            (change (Eq (Nat.add (VsM.heldBy (VsM.setCell cs l (VsM.Cell.keep old)) l) (VsM.keptBy scs l))
                        (Nat.add (VsM.heldBy cs l) (VsM.keptBy scs l))))
            (rw (VsM.heldBy_setCell_nochild cs l (VsM.Cell.keep old) old l hc hn hn1)))
          (exact (VsM.TallyAt.keep (VsM.Heap.mk cs nx ep scs) (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep old)) nx ep scs) l old (hi l old hc) (hz l old hc) hcnt)))
        (inr [hb]
          (have hm2 (Eq (VsM.cellAt (VsM.setCell cs l (VsM.Cell.keep old)) m) (Option.some c1)) (exact hm))
          (rw (VsM.ru.setCell_other cs l (VsM.Cell.keep old) m hb) :at hm2)
          (have hcm (Eq (VsM.counted (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep old)) nx ep scs) m) (VsM.counted (VsM.Heap.mk cs nx ep scs) m))
            (change (Eq (Nat.add (VsM.heldBy (VsM.setCell cs l (VsM.Cell.keep old)) m) (VsM.keptBy scs m))
                        (Nat.add (VsM.heldBy cs m) (VsM.keptBy scs m))))
            (rw (VsM.heldBy_setCell_nochild cs l (VsM.Cell.keep old) old m hc hn hn1)))
          (exact (VsM.TallyAt.transfer (VsM.Heap.mk cs nx ep scs) (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep old)) nx ep scs) m c1 (hi m c1 hm2) hcm)))))

    ;; a freed cell keeps no holder through a set whose new cell keeps none
    (theorem VsM.FreedZero.set
      [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope), scs2 (List VsM.Scope), l Nat, old VsM.Cell,
       c VsM.Cell]
      (=> (Eq (VsM.cellAt cs l) (Option.some old)) (VsM.FreedZeroAt c) (VsM.FreedZero (VsM.Heap.mk cs nx ep scs))
          (VsM.FreedZero (VsM.Heap.mk (VsM.setCell cs l c) nx ep scs2)))
      (intro hc hzc hz m c1 hm)
      (have hbc (Or (Eq (Nat.beq l m) true) (Eq (Nat.beq l m) false)) (exact (VsM.bool_cases (Nat.beq l m))))
      (cases hbc
        (inl [hb]
          (have he (Eq l m) (exact (VsM.ru.beq_eq l m hb)))
          (rw (<- he) :at hm)
          (have hm2 (Eq (VsM.cellAt (VsM.setCell cs l c) l) (Option.some c1)) (exact hm))
          (rw (VsM.ru.setCell_same cs l c old hc) :at hm2)
          (injection hm2 hc1)
          (rw (<- hc1))
          (exact hzc))
        (inr [hb]
          (have hm2 (Eq (VsM.cellAt (VsM.setCell cs l c) m) (Option.some c1)) (exact hm))
          (rw (VsM.ru.setCell_other cs l c m hb) :at hm2)
          (exact (hz m c1 hm2)))))

    (theorem VsM.FreedZeroAt.with_live [c VsM.Cell, n Nat] (VsM.FreedZeroAt (VsM.Cell.with c n VsM.St.live))
      (cases c (mk [b cls hs st kp] (exact True.intro))))

    (theorem VsM.FreedZeroAt.keep [c VsM.Cell] (VsM.FreedZeroAt (VsM.Cell.keep c))
      (cases c (mk [b cls hs st kp] (exact True.intro))))

    (theorem VsM.qz_nil_cons [k Nat, cell VsM.Cell, t (List (Prod Nat VsM.Cell))]
      (=> (Eq (VsM.queuedZero (List.cons (Prod.mk k cell) t)) (the (List Nat) List.nil))
          (And (Eq (VsM.QZ cell) false) (Eq (VsM.queuedZero t) (the (List Nat) List.nil))))
      (intro h)
      (have h1 (Eq (if (VsM.QZ cell) (List.cons k (VsM.queuedZero t)) (VsM.queuedZero t)) (the (List Nat) List.nil))
        (exact h))
      (have hbc (Or (Eq (VsM.QZ cell) true) (Eq (VsM.QZ cell) false)) (exact (VsM.bool_cases (VsM.QZ cell))))
      (cases hbc
        (inl [hq]
          (rw hq :at h1)
          (have h2 (Eq (List.cons k (VsM.queuedZero t)) (the (List Nat) List.nil)) (exact h1))
          (discriminate h2))
        (inr [hq]
          (rw hq :at h1)
          (constructor)
          (next (exact hq))
          (next (exact h1)))))

    (theorem VsM.qz_setCell [cs (List (Prod Nat VsM.Cell))]
      (forall [l Nat, c VsM.Cell]
        (=> (Eq (VsM.queuedZero cs) (the (List Nat) List.nil)) (Eq (VsM.QZ c) false)
            (Eq (VsM.queuedZero (VsM.setCell cs l c)) (the (List Nat) List.nil))))
      (induction cs
        (nil (intro l c h hq) (rfl))
        (cons [p t ih] (intro l c h hq)
          (cases p (mk [k cell]
            (have hct (And (Eq (VsM.QZ cell) false) (Eq (VsM.queuedZero t) (the (List Nat) List.nil)))
              (exact (VsM.qz_nil_cons k cell t h)))
            (cases hct (intro [hq1 ht]
              (change (Eq (VsM.queuedZero (if (Nat.beq k l) (List.cons (Prod.mk k c) t)
                                              (List.cons (Prod.mk k cell) (VsM.setCell t l c))))
                          (the (List Nat) List.nil)))
              (generalize (Nat.beq k l) bk)
              (cases bk
                (false
                  (change (Eq (if (VsM.QZ cell) (List.cons k (VsM.queuedZero (VsM.setCell t l c)))
                                  (VsM.queuedZero (VsM.setCell t l c)))
                              (the (List Nat) List.nil)))
                  (rw hq1) (rw (ih l c ht hq)) (rfl))
                (true
                  (change (Eq (if (VsM.QZ c) (List.cons k (VsM.queuedZero t)) (VsM.queuedZero t))
                              (the (List Nat) List.nil)))
                  (rw hq) (rw ht) (rfl))))))))))

    (theorem VsM.QZ.with_live [c VsM.Cell, n Nat] (Eq (VsM.QZ (VsM.Cell.with c n VsM.St.live)) false)
      (cases c (mk [b cls hs st kp] (rfl))))

    (theorem VsM.QZ.keep [c VsM.Cell] (Eq (VsM.QZ (VsM.Cell.keep c)) false)
      (cases c (mk [b cls hs st kp] (rfl))))

    (theorem VsM.flush_flushed [k Nat, s VsM.S]
      (=> (VsM.Flushed (VsM.S.heap s)) (Eq (VsM.flush k s) s))
      (intro h)
      (have h1 (Eq (VsM.queuedZero (VsM.Heap.cells (VsM.S.heap s))) (the (List Nat) List.nil)) (exact h))
      (cases k
        (zero (rfl))
        (succ [j]
          (change (Eq (the VsM.S (match (VsM.queuedZero (VsM.Heap.cells (VsM.S.heap s)))
                                   (nil s)
                                   ((cons l t) (VsM.flush j (VsM.foldS VsM.freeCell (List.cons l t) s)))))
                      s))
          (rw h1) (rfl))))

    ;; ── heaps: HeapOk's three parts, through a set, a hold and an allocation ─────────────────────────────────────────────
    (theorem VsM.HeapOk.fresh [H VsM.Heap, h (VsM.HeapOk H)] (VsM.Fresh H)
      (cases h (intro [a b] (exact a))))
    (theorem VsM.HeapOk.fz [H VsM.Heap, h (VsM.HeapOk H)] (VsM.FreedZero H)
      (cases h (intro [a b] (cases b (intro [c d] (exact c))))))
    (theorem VsM.HeapOk.fl [H VsM.Heap, h (VsM.HeapOk H)] (VsM.Flushed H)
      (cases h (intro [a b] (cases b (intro [c d] (exact d))))))

    ;; a flushed heap has no cell at a count of zero in the queue
    (theorem VsM.qz_at [cs (List (Prod Nat VsM.Cell))]
      (forall [l Nat, c VsM.Cell]
        (=> (Eq (VsM.queuedZero cs) (the (List Nat) List.nil)) (Eq (VsM.cellAt cs l) (Option.some c))
            (Eq (VsM.QZ c) false)))
      (induction cs
        (nil (intro l c h hc) (discriminate hc))
        (cons [p t ih] (intro l c h hc)
          (cases p (mk [k cell]
            (have hct (And (Eq (VsM.QZ cell) false) (Eq (VsM.queuedZero t) (the (List Nat) List.nil)))
              (exact (VsM.qz_nil_cons k cell t h)))
            (cases hct (intro [hq1 ht]
              (have hc2 (Eq (if (Nat.beq k l) (Option.some cell) (VsM.cellAt t l)) (Option.some c)) (exact hc))
              (revert hc2)
              (generalize (Nat.beq k l) bk)
              (intro hc2)
              (cases bk
                (false (exact (ih l c ht hc2)))
                (true (injection hc2 e) (rw (<- e)) (exact hq1))))))))))

    (theorem VsM.FreedZeroAt.withBlk [c VsM.Cell, b VsM.B, h (VsM.FreedZeroAt c)] (VsM.FreedZeroAt (VsM.Cell.withBlk c b))
      (cases c (mk [b0 cls hs st kp] (exact h))))
    (theorem VsM.QZ.withBlk [c VsM.Cell, b VsM.B, h (Eq (VsM.QZ c) false)] (Eq (VsM.QZ (VsM.Cell.withBlk c b)) false)
      (cases c (mk [b0 cls hs st kp] (exact h))))

    ;; a set whose new cell has no holders if freed and is not queued at zero keeps FreedZero and Flushed
    (theorem VsM.HeapOk.set_parts [H VsM.Heap, l Nat, old VsM.Cell, c VsM.Cell,
                                   hoc (Eq (VsM.Heap.cell H l) (Option.some old)), hz (VsM.FreedZeroAt c),
                                   hq (Eq (VsM.QZ c) false), hok (VsM.HeapOk H)]
      (And (VsM.FreedZero (VsM.Heap.set H l c)) (VsM.Flushed (VsM.Heap.set H l c)))
      (cases H (mk [cs nx ep scs]
        (constructor)
        (next (exact (VsM.FreedZero.set cs nx ep scs scs l old c hoc hz (VsM.HeapOk.fz (VsM.Heap.mk cs nx ep scs) hok))))
        (next (exact (VsM.qz_setCell cs l c (VsM.HeapOk.fl (VsM.Heap.mk cs nx ep scs) hok) hq))))))

    (theorem VsM.HeapOk.hold [s VsM.S, l Nat, hok (VsM.HeapOk (VsM.S.heap s))] (VsM.HeapOk (VsM.S.heap (VsM.hold s l)))
      (cases s (mk [H c tr]
        (have hok0 (VsM.HeapOk H) (exact hok))
        (simp VsM.hold)
        (generalize (VsM.Heap.cell H l) oc :eq hoc)
        (cases oc
          (none (exact hok0))
          (some [cell]
            (have hp2 (And (VsM.FreedZero (VsM.Heap.set H l (VsM.Cell.with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live)))
                           (VsM.Flushed (VsM.Heap.set H l (VsM.Cell.with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live))))
              (exact (VsM.HeapOk.set_parts H l cell (VsM.Cell.with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live) hoc
                       (VsM.FreedZeroAt.with_live cell (Nat.succ (VsM.Cell.holders cell)))
                       (VsM.QZ.with_live cell (Nat.succ (VsM.Cell.holders cell))) hok0)))
            (cases hp2 (intro [hz2 hq2]
              (exact (And.intro
                       (VsM.ru.Same.fresh H (VsM.Heap.set H l (VsM.Cell.with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live))
                         (VsM.ru.Same.set H l cell (VsM.Cell.with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live) hoc
                           (VsM.ru.blk_with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live))
                         (VsM.HeapOk.fresh H hok0))
                       (And.intro hz2 hq2))))))))))

    (theorem VsM.HeapOk.fold [ls (List Nat)]
      (forall [s VsM.S] (=> (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapOk (VsM.S.heap (VsM.foldS VsM.hold ls s)))))
      (induction ls
        (nil (intro s h) (exact h))
        (cons [l t ih] (intro s h) (exact (ih (VsM.hold s l) (VsM.HeapOk.hold s l h))))))

    ;; an allocation adds a live cell: no freed cell gains a holder and nothing joins the queue
    (theorem VsM.alloc_fzq [cells (List (Prod Nat VsM.Cell)), next Nat, epoch Nat, scopes (List VsM.Scope),
                            scopes2 (List VsM.Scope), next2 Nat, b VsM.B, cls Nat, kp Bool,
                            hok (VsM.HeapOk (VsM.Heap.mk cells next epoch scopes))]
      (And (VsM.FreedZero (VsM.Heap.mk (List.cons (Prod.mk next (VsM.Cell.mk b cls 0 VsM.St.live kp)) cells) next2 epoch scopes2))
           (VsM.Flushed (VsM.Heap.mk (List.cons (Prod.mk next (VsM.Cell.mk b cls 0 VsM.St.live kp)) cells) next2 epoch scopes2)))
      (constructor)
      (next
        (intro k c hk)
        (have hk2 (Eq (if (Nat.beq next k) (Option.some (VsM.Cell.mk b cls 0 VsM.St.live kp)) (VsM.cellAt cells k))
                      (Option.some c))
          (exact hk))
        (revert hk2)
        (generalize (Nat.beq next k) bk)
        (intro hk2)
        (cases bk
          (false (exact (VsM.HeapOk.fz (VsM.Heap.mk cells next epoch scopes) hok k c hk2)))
          (true (injection hk2 e) (rw (<- e)) (exact True.intro))))
      (next
        (have hq (Eq (VsM.queuedZero cells) (the (List Nat) List.nil))
          (exact (VsM.HeapOk.fl (VsM.Heap.mk cells next epoch scopes) hok)))
        (change (Eq (if (VsM.QZ (VsM.Cell.mk b cls 0 VsM.St.live kp)) (List.cons next (VsM.queuedZero cells))
                        (VsM.queuedZero cells))
                    (the (List Nat) List.nil)))
        (exact hq)))

    ;; ── a loop: its scope, the values it keeps, and a body that leaves the state as it was ───────────────────────────────
    ;; what one evaluation leaves of the state it was given, whatever it answers; and the arguments'
    (def VsM.Res.state [res VsM.Res] VsM.S
      (match res ((ok v s) s) ((thrown v s) s) ((recur vs s) s) ((timeout s) s) ((noclaim why s) s) ((stuck cls s) s)))
    (def VsM.ResL.state [rl VsM.ResL] VsM.S (match rl ((ok vs s) s) ((stop res) (VsM.Res.state res))))
    ;; a plain event: no free, no host call, no eval; a plain trace is one of plain events
    (def VsM.Ev.plain [ev VsM.Ev] Bool
      (match ev ((free l c) false) ((host cap op args) false) ((evalIn ceiling) false) (_ true)))
    (defrec VsM.allPlain [] (tr (List VsM.Ev)) [] Bool
      (nil true)
      ((cons ev t) (VsM.and (VsM.Ev.plain ev) (rec t))))
    ;; the blocks allocated, by class, and the live count are the state's s0's: no typed rule yet allocates or frees
    (def VsM.CExt [s0 VsM.S, s VsM.S] Prop
      (And (Eq (VsM.Cost.allocs (VsM.S.cost s)) (VsM.Cost.allocs (VsM.S.cost s0)))
           (Eq (VsM.Cost.live (VsM.S.cost s)) (VsM.Cost.live (VsM.S.cost s0)))))
    (theorem VsM.CExt.refl [s VsM.S] (VsM.CExt s s) (constructor) (rfl) (rfl))
    (theorem VsM.CExt.trans [s1 VsM.S, s2 VsM.S, s3 VsM.S, h12 (VsM.CExt s1 s2), h23 (VsM.CExt s2 s3)] (VsM.CExt s1 s3)
      (cases h12 (intro [ha hb]
        (cases h23 (intro [hc hd]
          (constructor)
          (next (rw hc) (exact ha))
          (next (rw hd) (exact hb)))))))

    ;; a value whose cell, if it is a reference, is there and refers to no other: a scope close keeps it without the
    ;; tally counting a freed cell's children again
    (def VsM.Lone [H VsM.Heap, v VsM.V] Prop
      (match v
        ((vref l) (exists [c VsM.Cell] (And (Eq (VsM.Heap.cell H l) (Option.some c))
                                            (Eq (VsM.children (VsM.Cell.blk c)) (the (List Nat) List.nil)))))
        (_ True)))
    (defrec VsM.LoneL [H VsM.Heap] (vs (List VsM.V)) [] Prop
      (nil True)
      ((cons v t) (And (VsM.Lone H v) (rec t))))
    ;; values at a list of types, one by one
    (defrec VsM.ValTys [H VsM.Heap] (vs (List VsM.V)) [ts (List VsM.Ty)] Prop
      (nil (match ts (nil True) ((cons t r) False)))
      ((cons v rest) (match ts (nil False) ((cons t r) (And (VsM.ValTy H v t) (rec rest r))))))

    (theorem VsM.scal_noref [u VsM.V, d VsM.D, h (Eq (VsM.ru.scal u) (Option.some d))]
      (Eq (VsM.refOf u) (the (List Nat) List.nil))
      (cases u (vref [l] (discriminate h)))
      (all (rfl)))
    (theorem VsM.lone_of_plain [H VsM.Heap, v VsM.V, d VsM.D, hp (VsM.ru.Plain H v d)] (VsM.Lone H v)
      (cases v
        (vref [l]
          (cases hp (intro [u hu] (cases hu (intro [hb hs]
            (have hc (exists [cell VsM.Cell] (And (Eq (VsM.Heap.cell H l) (Option.some cell))
                                                  (Eq (VsM.Cell.blk cell) (VsM.B.bbox u))))
              (exact (VsM.ru.cell_of_blk H l (VsM.B.bbox u) hb)))
            (cases hc (intro [cell hc2] (cases hc2 (intro [hoc hcb]
              (change (exists [c VsM.Cell] (And (Eq (VsM.Heap.cell H l) (Option.some c))
                                                (Eq (VsM.children (VsM.Cell.blk c)) (the (List Nat) List.nil)))))
              (exists cell)
              (constructor)
              (next (exact hoc))
              (next (rw hcb) (exact (VsM.scal_noref u d hs)))))))))))))
      (all (exact True.intro)))
    ;; a value of a scalar type is lone: a scalar, or a reference to a box of one
    (theorem VsM.lone_of_scalar [H VsM.Heap, v VsM.V, t VsM.Ty, hv (VsM.ValTy H v t), ht (Eq (VsM.Ty.scalar t) true)]
      (VsM.Lone H v)
      (have hp (exists [d VsM.D] (VsM.ru.Plain H v d)) (exact (VsM.ru.scalar_plain H v t hv ht)))
      (cases hp (intro [d hd] (exact (VsM.lone_of_plain H v d hd)))))
    (theorem VsM.loneL_of [H VsM.Heap, vs (List VsM.V)]
      (forall [ts (List VsM.Ty)] (=> (VsM.ValTys H vs ts) (Eq (VsM.allScalar ts) true) (VsM.LoneL H vs)))
      (induction vs
        (nil (intro ts hv hs) (exact True.intro))
        (cons [v rest ih] (intro ts hv hs)
          (cases ts
            (nil (exfalso) (exact hv))
            (cons [t0 tr]
              (cases hv (intro [h1 h2]
                (have hs2 (And (Eq (VsM.Ty.scalar t0) true) (Eq (VsM.allScalar tr) true))
                  (exact (VsM.and_true (VsM.Ty.scalar t0) (VsM.allScalar tr) hs)))
                (cases hs2 (intro [hs3 hs4]
                  (exact (And.intro (VsM.lone_of_scalar H v t0 h1 hs3) (ih tr h2 hs4))))))))))))
    (theorem VsM.ValTys.mono [H VsM.Heap, H2 VsM.Heap, hle (VsM.HeapLe H H2), vs (List VsM.V)]
      (forall [ts (List VsM.Ty)] (=> (VsM.ValTys H vs ts) (VsM.ValTys H2 vs ts)))
      (induction vs
        (nil (intro ts h) (cases ts (nil (exact True.intro)) (cons [t r] (exfalso) (exact h))))
        (cons [v rest ih] (intro ts h)
          (cases ts
            (nil (exfalso) (exact h))
            (cons [t r] (cases h (intro [h1 h2] (exact (And.intro (VsM.ValTy.mono H H2 v t hle h1) (ih r h2))))))))))
    ;; a loop's values, newest local first, over the environment around it, at its binding types
    (theorem VsM.envTy_rev [H VsM.Heap, vs (List VsM.V)]
      (forall [ts (List VsM.Ty), env (List VsM.V), G VsM.Ctx]
        (=> (VsM.ValTys H vs ts) (VsM.EnvTy H env G) (VsM.EnvTy H (VsM.revAppend vs env) (VsM.ctxOf ts G))))
      (induction vs
        (nil (intro ts env G hv he)
          (cases ts (nil (exact he)) (cons [t r] (exfalso) (exact hv))))
        (cons [v rest ih] (intro ts env G hv he)
          (cases ts
            (nil (exfalso) (exact hv))
            (cons [t r]
              (cases hv (intro [h1 h2]
                (exact (ih r (List.cons v env) (List.cons (Prod.mk t VsM.Own.borrowed) G) h2 (And.intro h1 he))))))))))

    ;; every cell of H is a cell of H2, with the same block: its holders, state and kept flag may change
    (def VsM.CellsLe [H VsM.Heap, H2 VsM.Heap] Prop
      (forall [l Nat, c VsM.Cell]
        (=> (Eq (VsM.Heap.cell H l) (Option.some c))
            (exists [c2 VsM.Cell] (And (Eq (VsM.Heap.cell H2 l) (Option.some c2)) (Eq (VsM.Cell.blk c2) (VsM.Cell.blk c)))))))
    (theorem VsM.CellsLe.refl [H VsM.Heap] (VsM.CellsLe H H)
      (intro l c hc) (exists c) (constructor) (next (exact hc)) (rfl))
    (theorem VsM.CellsLe.trans [A VsM.Heap, B VsM.Heap, C VsM.Heap, hab (VsM.CellsLe A B), hbc (VsM.CellsLe B C)]
      (VsM.CellsLe A C)
      (intro l c hc)
      (have h1 (exists [c2 VsM.Cell] (And (Eq (VsM.Heap.cell B l) (Option.some c2)) (Eq (VsM.Cell.blk c2) (VsM.Cell.blk c))))
        (exact (hab l c hc)))
      (cases h1 (intro [c2 h2] (cases h2 (intro [hb hb2]
        (have h3 (exists [c3 VsM.Cell] (And (Eq (VsM.Heap.cell C l) (Option.some c3)) (Eq (VsM.Cell.blk c3) (VsM.Cell.blk c2))))
          (exact (hbc l c2 hb)))
        (cases h3 (intro [c3 h4] (cases h4 (intro [hc3 hb3]
          (exists c3) (constructor) (next (exact hc3)) (rw hb3) (exact hb2))))))))))
    (theorem VsM.CellsLe.le [H VsM.Heap, H2 VsM.Heap, h (VsM.CellsLe H H2)] (VsM.HeapLe H H2)
      (intro l b hb)
      (have hc (exists [cell VsM.Cell] (And (Eq (VsM.Heap.cell H l) (Option.some cell)) (Eq (VsM.Cell.blk cell) b)))
        (exact (VsM.ru.cell_of_blk H l b hb)))
      (cases hc (intro [c hc2] (cases hc2 (intro [hoc hcb]
        (have h2 (exists [c2 VsM.Cell] (And (Eq (VsM.Heap.cell H2 l) (Option.some c2)) (Eq (VsM.Cell.blk c2) (VsM.Cell.blk c))))
          (exact (h l c hoc)))
        (cases h2 (intro [c2 h3] (cases h3 (intro [hoc2 hb2]
          (change (Eq (VsM.ru.cb (VsM.Heap.cell H2 l)) (Option.some b)))
          (rw hoc2)
          (change (Eq (Option.some (VsM.Cell.blk c2)) (Option.some b)))
          (rw hb2) (rw hcb))))))))))
    (theorem VsM.CellsLe.lone [H VsM.Heap, H2 VsM.Heap, h (VsM.CellsLe H H2), v VsM.V, hl (VsM.Lone H v)] (VsM.Lone H2 v)
      (cases v
        (vref [l]
          (cases hl (intro [c hc] (cases hc (intro [hoc hch]
            (have h2 (exists [c2 VsM.Cell] (And (Eq (VsM.Heap.cell H2 l) (Option.some c2)) (Eq (VsM.Cell.blk c2) (VsM.Cell.blk c))))
              (exact (h l c hoc)))
            (cases h2 (intro [c2 h3] (cases h3 (intro [hoc2 hb2]
              (change (exists [c3 VsM.Cell] (And (Eq (VsM.Heap.cell H2 l) (Option.some c3))
                                                 (Eq (VsM.children (VsM.Cell.blk c3)) (the (List Nat) List.nil)))))
              (exists c2) (constructor) (next (exact hoc2)) (rw hb2) (exact hch)))))))))))
      (all (exact True.intro)))
    (theorem VsM.CellsLe.loneL [H VsM.Heap, H2 VsM.Heap, h (VsM.CellsLe H H2), vs (List VsM.V)]
      (=> (VsM.LoneL H vs) (VsM.LoneL H2 vs))
      (induction vs
        (nil (intro hl) (exact True.intro))
        (cons [v t ih] (intro hl)
          (cases hl (intro [h1 h2] (exact (And.intro (VsM.CellsLe.lone H H2 h v h1) (ih h2))))))))

    ;; a set of a cell to one with the same block keeps every cell and makes none
    (theorem VsM.cellsLe_setCell [cs (List (Prod Nat VsM.Cell)), l Nat, old VsM.Cell, new VsM.Cell, nx Nat, ep Nat,
                                  scs (List VsM.Scope), scs2 (List VsM.Scope),
                                  hoc (Eq (VsM.cellAt cs l) (Option.some old)), hb (Eq (VsM.Cell.blk new) (VsM.Cell.blk old))]
      (VsM.CellsLe (VsM.Heap.mk cs nx ep scs) (VsM.Heap.mk (VsM.setCell cs l new) nx ep scs2))
      (intro m c hm)
      (have hm2 (Eq (VsM.cellAt cs m) (Option.some c)) (exact hm))
      (have hbc (Or (Eq (Nat.beq l m) true) (Eq (Nat.beq l m) false)) (exact (VsM.bool_cases (Nat.beq l m))))
      (cases hbc
        (inl [hq]
          (have e (Eq l m) (exact (VsM.ru.beq_eq l m hq)))
          (rw (<- e) :at hm2)
          (rw hoc :at hm2)
          (injection hm2 e2)
          (exists new)
          (constructor)
          (next (change (Eq (VsM.cellAt (VsM.setCell cs l new) m) (Option.some new)))
                (rw (<- e))
                (exact (VsM.ru.setCell_same cs l new old hoc)))
          (rw hb) (rw e2))
        (inr [hq]
          (exists c)
          (constructor)
          (next (change (Eq (VsM.cellAt (VsM.setCell cs l new) m) (Option.some c)))
                (rw (VsM.ru.setCell_other cs l new m hq))
                (exact hm2))
          (rfl))))
    (theorem VsM.noNew_setCell [cs (List (Prod Nat VsM.Cell)), l Nat, old VsM.Cell, new VsM.Cell, nx Nat, ep Nat,
                                scs (List VsM.Scope), scs2 (List VsM.Scope), hoc (Eq (VsM.cellAt cs l) (Option.some old))]
      (forall [m Nat] (=> (Eq (VsM.Heap.cell (VsM.Heap.mk cs nx ep scs) m) (the (Option VsM.Cell) Option.none))
                          (Eq (VsM.Heap.cell (VsM.Heap.mk (VsM.setCell cs l new) nx ep scs2) m)
                              (the (Option VsM.Cell) Option.none))))
      (intro m hm)
      (have hm2 (Eq (VsM.cellAt cs m) (the (Option VsM.Cell) Option.none)) (exact hm))
      (have hbc (Or (Eq (Nat.beq l m) true) (Eq (Nat.beq l m) false)) (exact (VsM.bool_cases (Nat.beq l m))))
      (cases hbc
        (inl [hq]
          (have e (Eq l m) (exact (VsM.ru.beq_eq l m hq)))
          (rw (<- e) :at hm2) (rw hoc :at hm2) (discriminate hm2))
        (inr [hq]
          (change (Eq (VsM.cellAt (VsM.setCell cs l new) m) (the (Option VsM.Cell) Option.none)))
          (rw (VsM.ru.setCell_other cs l new m hq))
          (exact hm2))))
    (theorem VsM.blk_keep [c VsM.Cell] (Eq (VsM.Cell.blk (VsM.Cell.keep c)) (VsM.Cell.blk c))
      (cases c (mk [b0 c0 h0 st0 k0] (rfl))))

    ;; HeapOk through a set that keeps the block, the holders of a freed cell and the queue; HeapOk reads no scope
    (theorem VsM.HeapOk.set [H VsM.Heap, l Nat, old VsM.Cell, c VsM.Cell,
                             hoc (Eq (VsM.Heap.cell H l) (Option.some old)), hb (Eq (VsM.Cell.blk c) (VsM.Cell.blk old)),
                             hz (VsM.FreedZeroAt c), hq (Eq (VsM.QZ c) false), hok (VsM.HeapOk H)]
      (VsM.HeapOk (VsM.Heap.set H l c))
      (have hp2 (And (VsM.FreedZero (VsM.Heap.set H l c)) (VsM.Flushed (VsM.Heap.set H l c)))
        (exact (VsM.HeapOk.set_parts H l old c hoc hz hq hok)))
      (cases hp2 (intro [hz2 hq2]
        (exact (And.intro (VsM.ru.Same.fresh H (VsM.Heap.set H l c) (VsM.ru.Same.set H l old c hoc hb) (VsM.HeapOk.fresh H hok))
                          (And.intro hz2 hq2))))))
    (theorem VsM.HeapOk.scopes [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope), scs2 (List VsM.Scope),
                                h (VsM.HeapOk (VsM.Heap.mk cs nx ep scs))]
      (VsM.HeapOk (VsM.Heap.mk cs nx ep scs2))
      (cases h (intro [hf hr] (cases hr (intro [hz hq]
        (constructor)
        (next (intro k hk) (exact (hf k hk)))
        (constructor)
        (next (intro k c hc) (exact (hz k c hc)))
        (exact hq))))))

    ;; an empty scope counts no holder: pushed or popped, the tally stays
    (theorem VsM.counted_push [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope), l Nat]
      (Eq (VsM.counted (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) l)
          (VsM.counted (VsM.Heap.mk cs nx ep scs) l))
      (change (Eq (Nat.add (VsM.heldBy cs l) (Nat.add 0 (VsM.keptBy scs l))) (Nat.add (VsM.heldBy cs l) (VsM.keptBy scs l))))
      (rw (VsM.zero_add (VsM.keptBy scs l))))
    (theorem VsM.tally_push [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope),
                             h (VsM.TallyInv (VsM.Heap.mk cs nx ep scs))]
      (VsM.TallyInv (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)))
      (intro l c hc)
      (exact (VsM.TallyAt.transfer (VsM.Heap.mk cs nx ep scs)
               (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) l c (h l c hc)
               (VsM.counted_push cs nx ep scs l))))
    (theorem VsM.tally_pop [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope),
                            h (VsM.TallyInv (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)))]
      (VsM.TallyInv (VsM.Heap.mk cs nx ep scs))
      (intro l c hc)
      (have he (Eq (VsM.counted (VsM.Heap.mk cs nx ep scs) l)
                   (VsM.counted (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) l))
        (rw (VsM.counted_push cs nx ep scs l)))
      (exact (VsM.TallyAt.transfer (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs))
               (VsM.Heap.mk cs nx ep scs) l c (h l c hc) he)))

    ;; what a loop does to the state around it, from s to s2: every cell stays, with its block, and none is new;
    ;; HeapOk, TallyInv and a plain trace hold on if they held; no block is allocated and the live count stays
    (def VsM.KeepOut [s VsM.S, s2 VsM.S] Prop
      (And (VsM.CellsLe (VsM.S.heap s) (VsM.S.heap s2))
       (And (forall [l Nat] (=> (Eq (VsM.Heap.cell (VsM.S.heap s) l) (the (Option VsM.Cell) Option.none))
                                (Eq (VsM.Heap.cell (VsM.S.heap s2) l) (the (Option VsM.Cell) Option.none))))
        (And (=> (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapOk (VsM.S.heap s2)))
         (And (=> (VsM.TallyInv (VsM.S.heap s)) (VsM.TallyInv (VsM.S.heap s2)))
          (And (=> (Eq (VsM.allPlain (VsM.S.trace s)) true) (Eq (VsM.allPlain (VsM.S.trace s2)) true))
               (VsM.CExt s s2)))))))
    (theorem VsM.KeepOut.refl [s VsM.S] (VsM.KeepOut s s)
      (constructor) (next (exact (VsM.CellsLe.refl (VsM.S.heap s))))
      (constructor) (next (intro l h) (exact h))
      (constructor) (next (intro h) (exact h))
      (constructor) (next (intro h) (exact h))
      (constructor) (next (intro h) (exact h))
      (exact (VsM.CExt.refl s)))
    (theorem VsM.KeepOut.trans [s1 VsM.S, s2 VsM.S, s3 VsM.S, h12 (VsM.KeepOut s1 s2), h23 (VsM.KeepOut s2 s3)]
      (VsM.KeepOut s1 s3)
      (cases h12 (intro [a1 r1] (cases r1 (intro [b1 q1] (cases q1 (intro [c1 w1] (cases w1 (intro [d1 x1]
      (cases x1 (intro [e1 f1]
      (cases h23 (intro [a2 r2] (cases r2 (intro [b2 q2] (cases q2 (intro [c2 w2] (cases w2 (intro [d2 x2]
      (cases x2 (intro [e2 f2]
        (constructor) (next (exact (VsM.CellsLe.trans (VsM.S.heap s1) (VsM.S.heap s2) (VsM.S.heap s3) a1 a2)))
        (constructor) (next (intro l h) (exact (b2 l (b1 l h))))
        (constructor) (next (intro h) (exact (c2 (c1 h))))
        (constructor) (next (intro h) (exact (d2 (d1 h))))
        (constructor) (next (intro h) (exact (e2 (e1 h))))
        (exact (VsM.CExt.trans s1 s2 s3 f1 f2)))))))))))))))))))))))
    (theorem VsM.KeepOut.cl [s VsM.S, s2 VsM.S, h (VsM.KeepOut s s2)] (VsM.CellsLe (VsM.S.heap s) (VsM.S.heap s2))
      (cases h (intro [a r] (exact a))))
    (theorem VsM.KeepOut.ok [s VsM.S, s2 VsM.S, h (VsM.KeepOut s s2), hok (VsM.HeapOk (VsM.S.heap s))]
      (VsM.HeapOk (VsM.S.heap s2))
      (cases h (intro [a r] (cases r (intro [b q] (cases q (intro [c w] (exact (c hok)))))))))
    (theorem VsM.KeepOut.le [s VsM.S, s2 VsM.S, h (VsM.KeepOut s s2)] (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
      (exact (VsM.CellsLe.le (VsM.S.heap s) (VsM.S.heap s2) (VsM.KeepOut.cl s s2 h))))
    (theorem VsM.KeepOut.cext [s VsM.S, s2 VsM.S, h (VsM.KeepOut s s2)] (VsM.CExt s s2)
      (cases h (intro [a r] (cases r (intro [b q] (cases q (intro [c w] (cases w (intro [d x] (cases x (intro [e f]
        (exact f))))))))))))
    (theorem VsM.KeepOut.eq_r [s VsM.S, a VsM.S, b VsM.S, he (Eq a b), h (VsM.KeepOut s b)] (VsM.KeepOut s a)
      (rw he) (exact h))

    ;; a keep, with no scope open (the run keeps it) and under one (the innermost scope holds it)
    (theorem VsM.hold_eq [H VsM.Heap, cst VsM.Cost, tr (List VsM.Ev), l Nat, c VsM.Cell,
                          hc (Eq (VsM.Heap.cell H l) (Option.some c))]
      (Eq (VsM.hold (VsM.S.mk H cst tr) l)
          (VsM.S.mk (VsM.Heap.set H l (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live)) (VsM.Cost.hold cst)
                    (List.cons (VsM.Ev.hold l) tr)))
      (simp VsM.hold)
      (rw hc) (try (rfl)))
    (theorem VsM.keep_mark_eq [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, cst VsM.Cost, tr (List VsM.Ev), l Nat,
                               c VsM.Cell, hc (Eq (VsM.cellAt cs l) (Option.some c))]
      (Eq (VsM.keep (VsM.S.mk (VsM.Heap.mk cs nx ep List.nil) cst tr) (VsM.V.vref l))
          (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep c)) nx ep List.nil) cst tr))
      (change (Eq (the VsM.S (match (VsM.cellAt cs l)
                               (none (VsM.S.mk (VsM.Heap.mk cs nx ep List.nil) cst tr))
                               ((some cell) (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep cell)) nx ep List.nil)
                                                      cst tr))))
                  (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep c)) nx ep List.nil) cst tr)))
      (rw hc) (try (rfl)))
    (theorem VsM.keep_push_eq [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, lg (List Nat), ks (List Nat),
                               rest (List VsM.Scope), cst VsM.Cost, tr (List VsM.Ev), l Nat, c VsM.Cell,
                               hc (Eq (VsM.cellAt cs l) (Option.some c))]
      (Eq (VsM.keep (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) cst tr) (VsM.V.vref l))
          (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live)) nx ep
                                 (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest))
                    (VsM.Cost.hold cst) (List.cons (VsM.Ev.hold l) tr)))
      (change (Eq (VsM.S.withHeap
                    (VsM.hold (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) cst tr) l)
                    (VsM.Heap.withScopes
                      (VsM.S.heap (VsM.hold (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) cst tr) l))
                      (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest)))
                  (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live)) nx ep
                                         (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest))
                            (VsM.Cost.hold cst) (List.cons (VsM.Ev.hold l) tr))))
      (rw (VsM.hold_eq (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) cst tr l c hc))
      (try (rfl)))
    (theorem VsM.keepMark.out [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, cst VsM.Cost, tr (List VsM.Ev), l Nat,
                               c VsM.Cell, hc (Eq (VsM.cellAt cs l) (Option.some c)),
                               hn (Eq (VsM.children (VsM.Cell.blk c)) (the (List Nat) List.nil)),
                               hok (VsM.HeapOk (VsM.Heap.mk cs nx ep List.nil))]
      (VsM.KeepOut (VsM.S.mk (VsM.Heap.mk cs nx ep List.nil) cst tr)
                   (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep c)) nx ep List.nil) cst tr))
      (constructor)
      (next (exact (VsM.cellsLe_setCell cs l c (VsM.Cell.keep c) nx ep List.nil List.nil hc (VsM.blk_keep c))))
      (constructor)
      (next (exact (VsM.noNew_setCell cs l c (VsM.Cell.keep c) nx ep List.nil List.nil hc)))
      (constructor)
      (next (intro hok2)
        (exact (VsM.HeapOk.set (VsM.Heap.mk cs nx ep List.nil) l c (VsM.Cell.keep c) hc (VsM.blk_keep c)
                               (VsM.FreedZeroAt.keep c) (VsM.QZ.keep c) hok2)))
      (constructor)
      (next (intro hi)
        (exact (VsM.tally_markKept cs nx ep List.nil l c hc hn hi (VsM.HeapOk.fz (VsM.Heap.mk cs nx ep List.nil) hok))))
      (constructor)
      (next (intro hp) (exact hp))
      (constructor) (rfl) (rfl))
    (theorem VsM.keepPush.out [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, lg (List Nat), ks (List Nat),
                               rest (List VsM.Scope), cst VsM.Cost, tr (List VsM.Ev), l Nat, c VsM.Cell,
                               hc (Eq (VsM.cellAt cs l) (Option.some c)),
                               hn (Eq (VsM.children (VsM.Cell.blk c)) (the (List Nat) List.nil)),
                               hok (VsM.HeapOk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)))]
      (VsM.KeepOut (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) cst tr)
                   (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live)) nx ep
                                          (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest))
                             (VsM.Cost.hold cst) (List.cons (VsM.Ev.hold l) tr)))
      (constructor)
      (next (exact (VsM.cellsLe_setCell cs l c (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live) nx ep
                                         (List.cons (VsM.Scope.mk lg ks) rest) (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest)
                                         hc (VsM.ru.blk_with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live))))
      (constructor)
      (next (exact (VsM.noNew_setCell cs l c (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live) nx ep
                                       (List.cons (VsM.Scope.mk lg ks) rest) (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest)
                                       hc)))
      (constructor)
      (next (intro hok2)
        (exact (VsM.HeapOk.scopes (VsM.setCell cs l (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live)) nx ep
                                  (List.cons (VsM.Scope.mk lg ks) rest) (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest)
                 (VsM.HeapOk.set (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) l c
                                 (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live) hc
                                 (VsM.ru.blk_with c (Nat.succ (VsM.Cell.holders c)) VsM.St.live)
                                 (VsM.FreedZeroAt.with_live c (Nat.succ (VsM.Cell.holders c)))
                                 (VsM.QZ.with_live c (Nat.succ (VsM.Cell.holders c))) hok2))))
      (constructor)
      (next (intro hi)
        (exact (VsM.tally_keepPush cs nx ep lg ks rest l c hc hn hi
                 (VsM.HeapOk.fz (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) hok))))
      (constructor)
      (next (intro hp)
        (have hh (Eq (VsM.Ev.plain (VsM.Ev.hold l)) true) (rfl))
        (exact (VsM.true_and (VsM.Ev.plain (VsM.Ev.hold l)) (VsM.allPlain tr) hh hp)))
      (cases cst (mk [o1 a1 h1 d1 f1 l1 p1 c1] (constructor) (rfl) (rfl))))
    ;; (the state is s0: a keyword's and a symbol's field is named s)
    (theorem VsM.keep.out [s0 VsM.S, v VsM.V, hl (VsM.Lone (VsM.S.heap s0) v), hok (VsM.HeapOk (VsM.S.heap s0))]
      (VsM.KeepOut s0 (VsM.keep s0 v))
      (cases v
        (vref [l]
          (cases hl (intro [c hc2] (cases hc2 (intro [hoc hch]
            (cases s0 (mk [H cst tr] (cases H (mk [cs nx ep scs]
              (have hoc2 (Eq (VsM.cellAt cs l) (Option.some c)) (exact hoc))
              (have hok2 (VsM.HeapOk (VsM.Heap.mk cs nx ep scs)) (exact hok))
              (cases scs
                (nil
                  (exact (VsM.KeepOut.eq_r (VsM.S.mk (VsM.Heap.mk cs nx ep List.nil) cst tr)
                           (VsM.keep (VsM.S.mk (VsM.Heap.mk cs nx ep List.nil) cst tr) (VsM.V.vref l))
                           (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.keep c)) nx ep List.nil) cst tr)
                           (VsM.keep_mark_eq cs nx ep cst tr l c hoc2)
                           (VsM.keepMark.out cs nx ep cst tr l c hoc2 hch hok2))))
                (cons [sc rest]
                  (cases sc (mk [lg ks]
                    (exact (VsM.KeepOut.eq_r (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) cst tr)
                             (VsM.keep (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk lg ks) rest)) cst tr)
                                       (VsM.V.vref l))
                             (VsM.S.mk (VsM.Heap.mk (VsM.setCell cs l (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c))
                                                                                     VsM.St.live))
                                                    nx ep (List.cons (VsM.Scope.mk lg (List.cons l ks)) rest))
                                       (VsM.Cost.hold cst) (List.cons (VsM.Ev.hold l) tr))
                             (VsM.keep_push_eq cs nx ep lg ks rest cst tr l c hoc2)
                             (VsM.keepPush.out cs nx ep lg ks rest cst tr l c hoc2 hch hok2)))))))))))))))))
      (all (exact (VsM.KeepOut.refl s0))))
    (theorem VsM.keepAll.out [vs (List VsM.V)]
      (forall [s VsM.S] (=> (VsM.LoneL (VsM.S.heap s) vs) (VsM.HeapOk (VsM.S.heap s)) (VsM.KeepOut s (VsM.keepAll vs s))))
      (induction vs
        (nil (intro s hl hok) (exact (VsM.KeepOut.refl s)))
        (cons [v t ih] (intro s hl hok)
          (cases hl (intro [h1 h2]
            (have hk (VsM.KeepOut s (VsM.keep s v)) (exact (VsM.keep.out s v h1 hok)))
            (exact (VsM.KeepOut.trans s (VsM.keep s v) (VsM.keepAll t (VsM.keep s v)) hk
                     (ih (VsM.keep s v)
                         (VsM.CellsLe.loneL (VsM.S.heap s) (VsM.S.heap (VsM.keep s v)) (VsM.KeepOut.cl s (VsM.keep s v) hk) t h2)
                         (VsM.KeepOut.ok s (VsM.keep s v) hk hok)))))))))

    ;; a scope opened, and an empty one closed with its values: they are kept into the scope around it, and the flush
    ;; of a flushed heap frees nothing
    (theorem VsM.push.out [s VsM.S] (VsM.KeepOut s (VsM.pushScope s))
      (cases s (mk [H cst tr] (cases H (mk [cs nx ep scs]
        (constructor)
        (next (intro l c hc) (exists c) (constructor) (next (exact hc)) (rfl))
        (constructor)
        (next (intro l hc) (exact hc))
        (constructor)
        (next (intro hok) (exact (VsM.HeapOk.scopes cs nx ep scs (List.cons (VsM.Scope.mk List.nil List.nil) scs) hok)))
        (constructor)
        (next (intro hi) (exact (VsM.tally_push cs nx ep scs hi)))
        (constructor)
        (next (intro hp)
          (have hh (Eq (VsM.Ev.plain (VsM.Ev.scopeOpen (VsM.len scs))) true) (rfl))
          (exact (VsM.true_and (VsM.Ev.plain (VsM.Ev.scopeOpen (VsM.len scs))) (VsM.allPlain tr) hh hp)))
        (constructor) (rfl) (rfl))))))
    (theorem VsM.pop.out [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope), cst VsM.Cost,
                          tr (List VsM.Ev)]
      (VsM.KeepOut (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr)
                   (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)))
      (constructor)
      (next (intro l c hc) (exists c) (constructor) (next (exact hc)) (rfl))
      (constructor)
      (next (intro l hc) (exact hc))
      (constructor)
      (next (intro hok) (exact (VsM.HeapOk.scopes cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs) scs hok)))
      (constructor)
      (next (intro hi) (exact (VsM.tally_pop cs nx ep scs hi)))
      (constructor)
      (next (intro hp)
        (have hh (Eq (VsM.Ev.plain (VsM.Ev.scopeClose (VsM.len scs))) true) (rfl))
        (exact (VsM.true_and (VsM.Ev.plain (VsM.Ev.scopeClose (VsM.len scs))) (VsM.allPlain tr) hh hp)))
      (constructor) (rfl) (rfl))
    (theorem VsM.close.out [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope), cst VsM.Cost,
                            tr (List VsM.Ev), vs (List VsM.V),
                            hl (VsM.LoneL (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) vs),
                            hok (VsM.HeapOk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)))]
      (VsM.KeepOut (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr)
                   (VsM.closeScopeL (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr) vs))
      (have hp (VsM.KeepOut (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr)
                            (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)))
        (exact (VsM.pop.out cs nx ep scs cst tr)))
      (have hokP (VsM.HeapOk (VsM.Heap.mk cs nx ep scs))
        (exact (VsM.KeepOut.ok (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr)
                               (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)) hp hok)))
      (have hlP (VsM.LoneL (VsM.Heap.mk cs nx ep scs) vs)
        (exact (VsM.CellsLe.loneL (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs))
                                  (VsM.Heap.mk cs nx ep scs)
                                  (VsM.KeepOut.cl (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr)
                                                  (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst
                                                            (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)) hp)
                                  vs hl)))
      (have hk (VsM.KeepOut (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr))
                            (VsM.keepAll vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr))))
        (exact (VsM.keepAll.out vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr))
                                hlP hokP)))
      (have hokK (VsM.HeapOk (VsM.S.heap (VsM.keepAll vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst
                                                                   (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)))))
        (exact (VsM.KeepOut.ok (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr))
                               (VsM.keepAll vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst
                                                         (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)))
                               hk hokP)))
      (have he (Eq (VsM.closeScopeL (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr) vs)
                   (VsM.keepAll vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr))))
        (exact (VsM.flush_flushed (Nat.succ nx)
                 (VsM.keepAll vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)))
                 (VsM.HeapOk.fl (VsM.S.heap (VsM.keepAll vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst
                                                                      (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr))))
                                hokK))))
      (exact (VsM.KeepOut.eq_r (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr)
               (VsM.closeScopeL (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr) vs)
               (VsM.keepAll vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)))
               he
               (VsM.KeepOut.trans (VsM.S.mk (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs)) cst tr)
                                  (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr))
                                  (VsM.keepAll vs (VsM.S.mk (VsM.Heap.mk cs nx ep scs) cst
                                                            (List.cons (VsM.Ev.scopeClose (VsM.len scs)) tr)))
                                  hp hk))))

    ;; an evaluation that leaves the heap and the trace as they were and allocates nothing: a loop body's, which
    ;; runs no loop of its own (VsM.noLoop)
    (def VsM.Still [s VsM.S, s2 VsM.S] Prop
      (And (Eq (VsM.S.heap s2) (VsM.S.heap s)) (And (Eq (VsM.S.trace s2) (VsM.S.trace s)) (VsM.CExt s s2))))
    (theorem VsM.Still.refl [s VsM.S] (VsM.Still s s)
      (constructor) (next (rfl)) (constructor) (next (rfl)) (exact (VsM.CExt.refl s)))
    (theorem VsM.Still.trans [s1 VsM.S, s2 VsM.S, s3 VsM.S, h12 (VsM.Still s1 s2), h23 (VsM.Still s2 s3)] (VsM.Still s1 s3)
      (cases h12 (intro [a1 r1] (cases r1 (intro [b1 c1]
        (cases h23 (intro [a2 r2] (cases r2 (intro [b2 c2]
          (constructor) (next (rw a2) (exact a1))
          (constructor) (next (rw b2) (exact b1))
          (exact (VsM.CExt.trans s1 s2 s3 c1 c2)))))))))))
    (theorem VsM.Still.tick [s VsM.S, o VsM.Op] (VsM.Still s (VsM.S.tick s o))
      (cases s (mk [H c tr]
        (constructor) (next (rfl)) (constructor) (next (rfl))
        (cases c (mk [o1 a1 h1 d1 f1 l1 p1 c1] (constructor) (rfl) (rfl))))))
    (theorem VsM.Still.out [s VsM.S, s2 VsM.S, h (VsM.Still s s2)] (VsM.KeepOut s s2)
      (cases h (intro [hh hr] (cases hr (intro [ht hc]
        (constructor)
        (next (intro l c h1) (exists c) (constructor) (next (rw hh) (exact h1)) (rfl))
        (constructor)
        (next (intro l h1) (rw hh) (exact h1))
        (constructor)
        (next (intro h1) (rw hh) (exact h1))
        (constructor)
        (next (intro h1) (rw hh) (exact h1))
        (constructor)
        (next (intro h1) (rw ht) (exact h1))
        (exact hc))))))

    ;; ── the evaluator keeps types: by induction on the fuel, five walks at once ──────────────────────────────────────────
    ;; (if1 (loc i) a b) typed by ifNil, one step: the test is the local's own value, so the then arm runs with it
    ;; narrowed. Q is the walk's predicate (Post, Keeps, CKeeps), hz its timeout case, ih the walk at fuel j
    (theorem VsM.ifNil_step
      [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, Q (=> VsM.Ty VsM.Row VsM.S VsM.Res Prop),
       hz (forall [t VsM.Ty, r VsM.Row, s VsM.S] (Q t r s (VsM.Res.timeout s))), j Nat]
      (forall [G VsM.Ctx, i Nat, t0 VsM.Ty, o VsM.Own, a VsM.E, b VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (forall [G2 VsM.Ctx, e2 VsM.E, t2 VsM.Ty, r2 VsM.Row, env2 (List VsM.V), s2 VsM.S]
              (=> (VsM.HasType p G2 e2 t2 r2) (VsM.EnvTy (VsM.S.heap s2) env2 G2) (VsM.HeapOk (VsM.S.heap s2))
                  (Q t2 r2 s2 (VsM.ev p g h sc j env2 e2 s2))))
            (Eq (explicit VsM.nth (Prod VsM.Ty VsM.Own) G i) (Option.some (Prod.mk (VsM.Ty.nilOr t0) o)))
            (VsM.HasType p (VsM.ctxSet G i (Prod.mk t0 o)) a t r) (VsM.HasType p G b t r)
            (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (Q t r s (VsM.ev p g h sc (Nat.succ j) env (VsM.E.if1 (VsM.E.loc i) a b) s))))
      (cases j
        (zero (intro G i t0 o a b t r env s ih hi ha hb he hh) (exact (hz t r s)))
        (succ [k] (intro G i t0 o a b t r env s ih hi ha hb he hh)
          (have hl (exists [v VsM.V] (And (Eq (VsM.nth env i) (Option.some v)) (VsM.ValTy (VsM.S.heap s) v (VsM.Ty.nilOr t0))))
            (exact (VsM.EnvTy.lookup (VsM.S.heap s) env G i (VsM.Ty.nilOr t0) o he hi)))
          (cases hl (intro [v hv2] (cases hv2 (intro [h1 h2]
            (have hc (Eq (VsM.ev p g h sc (Nat.succ k) env (VsM.E.loc i) s) (VsM.Res.ok v s))
              (simp VsM.ev VsM.step) (rw h1) (rfl))
            (change (Q t r s (VsM.Res.bind (VsM.ev p g h sc (Nat.succ k) env (VsM.E.loc i) s)
                                           (fun [w VsM.V, s1 VsM.S]
                                             (if (VsM.truthy w) (VsM.ev p g h sc (Nat.succ k) env a s1)
                                                 (VsM.ev p g h sc (Nat.succ k) env b s1))))))
            (rw hc)
            (change (Q t r s (if (VsM.truthy v) (VsM.ev p g h sc (Nat.succ k) env a s)
                                 (VsM.ev p g h sc (Nat.succ k) env b s))))
            (have hb2 (Or (Eq (VsM.truthy v) true) (Eq (VsM.truthy v) false))
              (generalize (VsM.truthy v) tv) (cases tv (false (right) (rfl)) (true (left) (rfl))))
            (cases hb2
              (inl [ht1] (rw ht1)
                (exact (ih (VsM.ctxSet G i (Prod.mk t0 o)) a t r env s ha
                           (VsM.EnvTy.set (VsM.S.heap s) env G i v t0 o he h1
                                          (VsM.ValTy.narrow (VsM.S.heap s) v t0 h2 ht1))
                           hh)))
              (inr [hf1] (rw hf1) (exact (ih G b t r env s hb he hh)))))))))))

    ;; what an evaluation that stopped early answers (an argument's, a recur's arguments'): never a value or a recur
    (def VsM.PostS [r VsM.Row, H VsM.Heap, res VsM.Res] Prop
      (match res
        ((ok v s) False)
        ((thrown v s) (And (Eq (VsM.Row.throws r) true)
                           (And (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapLe H (VsM.S.heap s)))))
        ((recur vs s) False)
        ((timeout s) True)
        ((noclaim why s) True)
        ((stuck cls s) False)))
    ;; what arguments answer: their values at their types, or the result they stopped with
    (def VsM.PostL [ts (List VsM.Ty), r VsM.Row, H VsM.Heap, rl VsM.ResL] Prop
      (match rl
        ((ok vs s) (And (VsM.ValTys (VsM.S.heap s) vs ts)
                        (And (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapLe H (VsM.S.heap s)))))
        ((stop res) (VsM.PostS r H res))))
    ;; what a loop's body answers: VsM.Post, and a recur with values at the loop's binding types ts
    (def VsM.PostB [ts (List VsM.Ty), t VsM.Ty, r VsM.Row, H VsM.Heap, res VsM.Res] Prop
      (match res
        ((ok v s) (And (VsM.ValTy (VsM.S.heap s) v t) (And (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapLe H (VsM.S.heap s)))))
        ((thrown v s) (And (Eq (VsM.Row.throws r) true)
                           (And (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapLe H (VsM.S.heap s)))))
        ((recur vs s) (And (VsM.ValTys (VsM.S.heap s) vs ts)
                           (And (VsM.HeapOk (VsM.S.heap s)) (VsM.HeapLe H (VsM.S.heap s)))))
        ((timeout s) True)
        ((noclaim why s) True)
        ((stuck cls s) False)))

    (theorem VsM.PostS.post [t VsM.Ty, r VsM.Row, H VsM.Heap, res VsM.Res, h (VsM.PostS r H res)] (VsM.Post t r H res)
      (cases res
        (ok [v s] (exfalso) (exact h))
        (thrown [v s] (exact h))
        (recur [vs s] (exact h))
        (timeout [s] (exact True.intro))
        (noclaim [why s] (exact True.intro))
        (stuck [cls s] (exact h))))
    (theorem VsM.PostS.postB [ts (List VsM.Ty), t VsM.Ty, r VsM.Row, H VsM.Heap, res VsM.Res, h (VsM.PostS r H res)]
      (VsM.PostB ts t r H res)
      (cases res
        (ok [v s] (exfalso) (exact h))
        (thrown [v s] (exact h))
        (recur [vs s] (exfalso) (exact h))
        (timeout [s] (exact True.intro))
        (noclaim [why s] (exact True.intro))
        (stuck [cls s] (exact h))))
    (theorem VsM.PostS.mono [r VsM.Row, H0 VsM.Heap, H VsM.Heap, res VsM.Res, hle (VsM.HeapLe H0 H),
                             h (VsM.PostS r H res)]
      (VsM.PostS r H0 res)
      (cases res
        (ok [v s] (exact h))
        (thrown [v s]
          (cases h (intro [hth hr] (cases hr (intro [hok hl]
            (exact (And.intro hth (And.intro hok (VsM.HeapLe.trans H0 H (VsM.S.heap s) hle hl)))))))))
        (recur [vs s] (exact h))
        (timeout [s] (exact h))
        (noclaim [why s] (exact h))
        (stuck [cls s] (exact h))))
    (theorem VsM.Post.postB [ts (List VsM.Ty), t VsM.Ty, r VsM.Row, H VsM.Heap, res VsM.Res, h (VsM.Post t r H res)]
      (VsM.PostB ts t r H res)
      (cases res
        (ok [v s] (exact h))
        (thrown [v s] (exact h))
        (recur [vs s] (exfalso) (exact h))
        (timeout [s] (exact True.intro))
        (noclaim [why s] (exact True.intro))
        (stuck [cls s] (exact h))))
    (theorem VsM.PostB.mono [ts (List VsM.Ty), t VsM.Ty, r VsM.Row, H0 VsM.Heap, H VsM.Heap, res VsM.Res,
                             hle (VsM.HeapLe H0 H), h (VsM.PostB ts t r H res)]
      (VsM.PostB ts t r H0 res)
      (cases res
        (ok [v s]
          (cases h (intro [hv hr] (cases hr (intro [hok hl]
            (exact (And.intro hv (And.intro hok (VsM.HeapLe.trans H0 H (VsM.S.heap s) hle hl)))))))))
        (thrown [v s]
          (cases h (intro [hv hr] (cases hr (intro [hok hl]
            (exact (And.intro hv (And.intro hok (VsM.HeapLe.trans H0 H (VsM.S.heap s) hle hl)))))))))
        (recur [vs s]
          (cases h (intro [hv hr] (cases hr (intro [hok hl]
            (exact (And.intro hv (And.intro hok (VsM.HeapLe.trans H0 H (VsM.S.heap s) hle hl)))))))))
        (timeout [s] (exact h))
        (noclaim [why s] (exact h))
        (stuck [cls s] (exact h))))
    (theorem VsM.PostB.bind [t1 VsM.Ty, ts (List VsM.Ty), t VsM.Ty, r VsM.Row, H VsM.Heap, res VsM.Res,
                             k (=> VsM.V VsM.S VsM.Res),
                             h (VsM.Post t1 r H res),
                             hk (forall [v VsM.V, s1 VsM.S]
                                  (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                                      (VsM.HeapLe H (VsM.S.heap s1))
                                      (VsM.PostB ts t r H (k v s1))))]
      (VsM.PostB ts t r H (VsM.Res.bind res k))
      (cases res
        (ok [v s] (cases h (intro [hv hr] (cases hr (intro [hok hl] (exact (hk v s hv hok hl)))))))
        (thrown [v s] (exact h))
        (recur [vs s] (exfalso) (exact h))
        (timeout [s] (exact True.intro))
        (noclaim [why s] (exact True.intro))
        (stuck [cls s] (exact h))))

    ;; one step of VsM.evArgs over e's answer r, the rest's evaluation k waiting for the state r leaves (VsM.evArgs's
    ;; econs arm, verbatim)
    (def VsM.argsStep [r VsM.Res, k (=> VsM.S VsM.ResL)] VsM.ResL
      (match r
        ((ok v s1) (match (k s1)
                     ((ok vs s2) (VsM.ResL.ok (List.cons v vs) s2))
                     ((stop r1) (VsM.ResL.stop r1))))
        ((thrown v s1) (VsM.ResL.stop (VsM.Res.thrown v s1)))
        ((recur vs s1) (VsM.ResL.stop (VsM.Res.recur vs s1)))
        ((timeout s1) (VsM.ResL.stop (VsM.Res.timeout s1)))
        ((noclaim why s1) (VsM.ResL.stop (VsM.Res.noclaim why s1)))
        ((stuck cls s1) (VsM.ResL.stop (VsM.Res.stuck cls s1)))))

    ;; HasTypes taken apart: no expressions at no types, or the first at the first type and the rest at the rest
    (def VsM.TysInv [p VsM.Prog, G VsM.Ctx, es VsM.Es, ts (List VsM.Ty), r VsM.Row] Prop
      (match es
        (enil (Eq ts (the (List VsM.Ty) List.nil)))
        ((econs e rest) (exists [t1 VsM.Ty]
                          (exists [ts2 (List VsM.Ty)]
                            (And (Eq ts (List.cons t1 ts2))
                                 (And (VsM.HasType p G e t1 r) (VsM.HasTypes p G rest ts2 r))))))))
    (theorem VsM.HasTypes.inv [p VsM.Prog, G VsM.Ctx, es VsM.Es, ts (List VsM.Ty), r VsM.Row,
                               hts (VsM.HasTypes p G es ts r)]
      (VsM.TysInv p G es ts r)
      (cases hts
        (enil [G r] (rfl))
        (econs [G e rest t1 ts2 r h1 h2]
          (change (exists [t3 VsM.Ty]
                    (exists [ts3 (List VsM.Ty)]
                      (And (Eq (List.cons t1 ts2) (List.cons t3 ts3))
                           (And (VsM.HasType p G e t3 r) (VsM.HasTypes p G rest ts3 r))))))
          (exists t1) (exists ts2)
          (constructor) (next (rfl))
          (constructor) (next (exact h1))
          (exact h2))))

    ;; f holds of every expression of es; any is the f that holds of all
    (defrec VsM.allE [f (=> VsM.E Bool)] (es VsM.Es) [] Bool
      (enil true)
      ((econs e rest) (VsM.and (f e) (rec rest))))
    (def VsM.anyE [e VsM.E] Bool true)
    (theorem VsM.allE_any [es VsM.Es] (Eq (VsM.allE VsM.anyE es) true)
      (induction es
        (enil (rfl))
        (econs [e rest ihe ihr] (exact ihr))))
    (theorem VsM.allE_noLoop [es VsM.Es] (=> (Eq (VsM.noLoops es) true) (Eq (VsM.allE VsM.noLoop es) true))
      (induction es
        (enil (intro h) (rfl))
        (econs [e rest ihe ihr] (intro h)
          (have h2 (And (Eq (VsM.noLoop e) true) (Eq (VsM.noLoops rest) true))
            (exact (VsM.and_true (VsM.noLoop e) (VsM.noLoops rest) h)))
          (cases h2 (intro [h3 h4]
            (change (Eq (VsM.and (VsM.noLoop e) (VsM.allE VsM.noLoop rest)) true))
            (rw h3)
            (exact (ihr h4)))))))

    ;; the five walks at fuel n. A: a typed expression answers its type (theorem 1's invariant). SA: one with no loop
    ;; leaves the heap and the trace as they were. B and SB: the same of a loop's body, whose recur answers values at
    ;; the binding types. C: one pass of a loop over values at its binding types answers its type, and what it leaves
    ;; is kept out (VsM.KeepOut): the scope it opened is closed, its values kept into the scope around it
    (def VsM.WA [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat] Prop
      (forall [G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasType p G e t r) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.Post t r (VsM.S.heap s) (VsM.ev p g h sc n env e s)))))
    (def VsM.WSA [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat] Prop
      (forall [G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasType p G e t r) (Eq (VsM.noLoop e) true) (VsM.EnvTy (VsM.S.heap s) env G)
            (VsM.HeapOk (VsM.S.heap s))
            (VsM.Still s (VsM.Res.state (VsM.ev p g h sc n env e s))))))
    (def VsM.WB [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat] Prop
      (forall [G VsM.Ctx, ts (List VsM.Ty), e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasTypeB p G ts e t r) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.PostB ts t r (VsM.S.heap s) (VsM.ev p g h sc n env e s)))))
    (def VsM.WSB [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat] Prop
      (forall [G VsM.Ctx, ts (List VsM.Ty), e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasTypeB p G ts e t r) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.Still s (VsM.Res.state (VsM.ev p g h sc n env e s))))))
    (def VsM.WC [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat] Prop
      (forall [G VsM.Ctx, ts (List VsM.Ty), body VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), vs (List VsM.V), s VsM.S]
        (=> (VsM.HasTypeB p (VsM.ctxOf ts G) ts body t r) (Eq (VsM.allScalar ts) true) (Eq (VsM.Ty.scalar t) true)
            (Eq (VsM.Row.throws r) false) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.ValTys (VsM.S.heap s) vs ts)
            (VsM.HeapOk (VsM.S.heap s))
            (And (VsM.Post t r (VsM.S.heap s) (VsM.evLoop (VsM.ev p g h sc n) env body vs s))
                 (VsM.KeepOut s (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc n) env body vs s)))))))
    (def VsM.Walk [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat] Prop
      (And (VsM.WA p g h sc n)
           (And (VsM.WSA p g h sc n) (And (VsM.WB p g h sc n) (And (VsM.WSB p g h sc n) (VsM.WC p g h sc n))))))

    ;; typed arguments answer values at their types (by induction on them)
    (theorem VsM.args_post [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat, wa (VsM.WA p g h sc j), es VsM.Es]
      (forall [G VsM.Ctx, ts (List VsM.Ty), r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasTypes p G es ts r) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.PostL ts r (VsM.S.heap s) (VsM.evArgs (VsM.ev p g h sc j) env es s))))
      (induction es
        (enil (intro G ts r env s hts he hh)
          (have hn (Eq ts (the (List VsM.Ty) List.nil)) (exact (VsM.HasTypes.inv p G VsM.Es.enil ts r hts)))
          (rw hn)
          (exact (And.intro True.intro (And.intro hh (VsM.HeapLe.refl (VsM.S.heap s))))))
        (econs [e rest ihe ihr] (intro G ts r env s hts he hh)
          (have hinv (exists [t1 VsM.Ty]
                       (exists [ts2 (List VsM.Ty)]
                         (And (Eq ts (List.cons t1 ts2)) (And (VsM.HasType p G e t1 r) (VsM.HasTypes p G rest ts2 r)))))
            (exact (VsM.HasTypes.inv p G (VsM.Es.econs e rest) ts r hts)))
          (cases hinv (intro [t1 hx] (cases hx (intro [ts2 hy] (cases hy (intro [heq hz] (cases hz (intro [h1 h2]
            (rw heq)
            (have hpost (VsM.Post t1 r (VsM.S.heap s) (VsM.ev p g h sc j env e s)) (exact (wa G e t1 r env s h1 he hh)))
            (change (VsM.PostL (List.cons t1 ts2) r (VsM.S.heap s)
                               (VsM.argsStep (VsM.ev p g h sc j env e s)
                                             (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc j) env rest s1)))))
            (revert hpost) (generalize (VsM.ev p g h sc j env e s) x) (intro hpost)
            (cases x
              (ok [v s1]
                (cases hpost (intro [hv hpr] (cases hpr (intro [hok hl]
                  (have hr2 (VsM.PostL ts2 r (VsM.S.heap s1) (VsM.evArgs (VsM.ev p g h sc j) env rest s1))
                    (exact (ihr G ts2 r env s1 h2 (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hl env G he) hok)))
                  (simp VsM.argsStep)
                  (revert hr2) (generalize (VsM.evArgs (VsM.ev p g h sc j) env rest s1) q) (intro hr2)
                  (cases q
                    (ok [vs s2]
                      (cases hr2 (intro [hvs hr3] (cases hr3 (intro [hok2 hl2]
                        (exact (And.intro (And.intro (VsM.ValTy.mono (VsM.S.heap s1) (VsM.S.heap s2) v t1 hl2 hv) hvs)
                                          (And.intro hok2 (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap s2)
                                                                            hl hl2)))))))))
                    (stop [r1] (exact (VsM.PostS.mono r (VsM.S.heap s) (VsM.S.heap s1) r1 hl hr2)))))))))
              (thrown [v s1] (exact hpost))
              (recur [vs s1] (exfalso) (exact hpost))
              (timeout [s1] (exact True.intro))
              (noclaim [why s1] (exact True.intro))
              (stuck [cls s1] (exfalso) (exact hpost))))))))))))))

    ;; arguments keep a relation R between states that each of their evaluations keeps (R reflexive and transitive),
    ;; where f holds of each: VsM.Still with f VsM.noLoop, VsM.Ext and VsM.CExt with f VsM.anyE
    (theorem VsM.args_rel
      [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat, R (=> VsM.S VsM.S Prop), f (=> VsM.E Bool),
       hrefl (forall [s VsM.S] (R s s)),
       htrans (forall [s1 VsM.S, s2 VsM.S, s3 VsM.S] (=> (R s1 s2) (R s2 s3) (R s1 s3))),
       wa (VsM.WA p g h sc j),
       hq (forall [G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
            (=> (VsM.HasType p G e t r) (Eq (f e) true) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
                (R s (VsM.Res.state (VsM.ev p g h sc j env e s))))),
       es VsM.Es]
      (forall [G VsM.Ctx, ts (List VsM.Ty), r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasTypes p G es ts r) (Eq (VsM.allE f es) true) (VsM.EnvTy (VsM.S.heap s) env G)
            (VsM.HeapOk (VsM.S.heap s))
            (R s (VsM.ResL.state (VsM.evArgs (VsM.ev p g h sc j) env es s)))))
      (induction es
        (enil (intro G ts r env s hts hf he hh) (exact (hrefl s)))
        (econs [e rest ihe ihr] (intro G ts r env s hts hf he hh)
          (have hinv (exists [t1 VsM.Ty]
                       (exists [ts2 (List VsM.Ty)]
                         (And (Eq ts (List.cons t1 ts2)) (And (VsM.HasType p G e t1 r) (VsM.HasTypes p G rest ts2 r)))))
            (exact (VsM.HasTypes.inv p G (VsM.Es.econs e rest) ts r hts)))
          (have hf2 (And (Eq (f e) true) (Eq (VsM.allE f rest) true)) (exact (VsM.and_true (f e) (VsM.allE f rest) hf)))
          (cases hinv (intro [t1 hx] (cases hx (intro [ts2 hy] (cases hy (intro [heq hz] (cases hz (intro [h1 h2]
            (cases hf2 (intro [hf3 hf4]
              (have hpost (VsM.Post t1 r (VsM.S.heap s) (VsM.ev p g h sc j env e s)) (exact (wa G e t1 r env s h1 he hh)))
              (have hr1 (R s (VsM.Res.state (VsM.ev p g h sc j env e s))) (exact (hq G e t1 r env s h1 hf3 he hh)))
              (change (R s (VsM.ResL.state (VsM.argsStep (VsM.ev p g h sc j env e s)
                                                         (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc j) env rest s1))))))
              (revert hpost) (generalize (VsM.ev p g h sc j env e s) x) (intro hpost hr1)
              (cases x
                (ok [v s1]
                  (cases hpost (intro [hv hpr] (cases hpr (intro [hok hl]
                    (have hr2 (R s1 (VsM.ResL.state (VsM.evArgs (VsM.ev p g h sc j) env rest s1)))
                      (exact (ihr G ts2 r env s1 h2 hf4 (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hl env G he) hok)))
                    (simp VsM.argsStep)
                    (revert hr2) (generalize (VsM.evArgs (VsM.ev p g h sc j) env rest s1) q) (intro hr2)
                    (cases q
                      (ok [vs s2] (exact (htrans s s1 s2 hr1 hr2)))
                      (stop [r1] (exact (htrans s s1 (VsM.Res.state r1) hr1 hr2)))))))))
                (thrown [v s1] (exact hr1))
                (recur [vs s1] (exact hr1))
                (timeout [s1] (exact hr1))
                (noclaim [why s1] (exact hr1))
                (stuck [cls s1] (exact hr1))))))))))))))))

    ;; a loop's new bindings are literals: they answer themselves, or time out at fuel 0
    (theorem VsM.evArgs_lits [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, m Nat, env (List VsM.V),
                              vs (List VsM.V)]
      (forall [s VsM.S] (Eq (VsM.evArgs (VsM.ev p g h sc (Nat.succ m)) env (VsM.lits vs) s) (VsM.ResL.ok vs s)))
      (induction vs
        (nil (intro s) (rfl))
        (cons [v t ih] (intro s)
          (change (Eq (VsM.argsStep (VsM.Res.ok v s)
                                    (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc (Nat.succ m)) env (VsM.lits t) s1)))
                      (VsM.ResL.ok (List.cons v t) s)))
          (simp VsM.argsStep)
          (rw (ih s))
          (try (rfl)))))
    (theorem VsM.evArgs_lits_cases [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat, env (List VsM.V),
                                    vs (List VsM.V), s VsM.S]
      (Or (Eq (VsM.evArgs (VsM.ev p g h sc j) env (VsM.lits vs) s) (VsM.ResL.ok vs s))
          (Eq (VsM.evArgs (VsM.ev p g h sc j) env (VsM.lits vs) s) (VsM.ResL.stop (VsM.Res.timeout s))))
      (cases j
        (zero (cases vs (nil (left) (rfl)) (cons [v t] (right) (rfl))))
        (succ [m] (left) (exact (VsM.evArgs_lits p g h sc m env vs s)))))

    ;; a still evaluation through a bind, two arguments and an op
    (theorem VsM.Still.bind [t1 VsM.Ty, r VsM.Row, s0 VsM.S, res VsM.Res, k (=> VsM.V VsM.S VsM.Res),
                             hp (VsM.Post t1 r (VsM.S.heap s0) res), h (VsM.Still s0 (VsM.Res.state res)),
                             hk (forall [v VsM.V, s1 VsM.S]
                                  (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                                      (VsM.HeapLe (VsM.S.heap s0) (VsM.S.heap s1))
                                      (VsM.Still s1 (VsM.Res.state (k v s1)))))]
      (VsM.Still s0 (VsM.Res.state (VsM.Res.bind res k)))
      (cases res
        (ok [v s] (cases hp (intro [hv hr] (cases hr (intro [hok hl]
          (exact (VsM.Still.trans s0 s (VsM.Res.state (k v s)) h (hk v s hv hok hl))))))))
        (thrown [v s] (exact h))
        (recur [vs s] (exact h))
        (timeout [s] (exact h))
        (noclaim [why s] (exact h))
        (stuck [cls s] (exact h))))
    (theorem VsM.Still.args2
      [ih VsM.EvalFn, env (List VsM.V), a VsM.E, b VsM.E, s VsM.S, ta VsM.Ty, tb VsM.Ty, r VsM.Row,
       k (=> (List VsM.V) VsM.S VsM.Res),
       pa (VsM.Post ta r (VsM.S.heap s) (ih env a s)), ka (VsM.Still s (VsM.Res.state (ih env a s))),
       hb (forall [s1 VsM.S] (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                                  (VsM.Post tb r (VsM.S.heap s1) (ih env b s1)))),
       kb (forall [s1 VsM.S] (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                                  (VsM.Still s1 (VsM.Res.state (ih env b s1))))),
       hk (forall [va VsM.V, vb VsM.V, s2 VsM.S]
            (=> (VsM.ValTy (VsM.S.heap s2) va ta) (VsM.ValTy (VsM.S.heap s2) vb tb)
                (VsM.HeapOk (VsM.S.heap s2)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
                (VsM.Still s2 (VsM.Res.state (k (List.cons va (List.cons vb List.nil)) s2)))))]
      (VsM.Still s (VsM.Res.state (VsM.ResL.bind (VsM.evArgs ih env (VsM.Es.econs a (VsM.Es.econs b VsM.Es.enil)) s) k)))
      (simp VsM.evArgs VsM.ResL.bind)
      (revert pa) (generalize (ih env a s) ra) (intro pa ka hb kb hk)
      (cases ra
        (ok [va s1]
          (cases pa (intro [hva hr] (cases hr (intro [hok1 hle1]
            (simp)
            (have hb1 (VsM.Post tb r (VsM.S.heap s1) (ih env b s1)) (exact (hb s1 hok1 hle1)))
            (have kb1 (VsM.Still s1 (VsM.Res.state (ih env b s1))) (exact (kb s1 hok1 hle1)))
            (revert hb1) (generalize (ih env b s1) rb) (intro hb1 kb1)
            (cases rb
              (ok [vb s2]
                (cases hb1 (intro [hvb hr2] (cases hr2 (intro [hok2 hle2]
                  (exact (VsM.Still.trans s s1 (VsM.Res.state (k (List.cons va (List.cons vb List.nil)) s2)) ka
                           (VsM.Still.trans s1 s2 (VsM.Res.state (k (List.cons va (List.cons vb List.nil)) s2)) kb1
                             (hk va vb s2 (VsM.ValTy.mono (VsM.S.heap s1) (VsM.S.heap s2) va ta hle2 hva) hvb hok2
                                 (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap s2) hle1 hle2))))))))))
              (thrown [vb s2] (exact (VsM.Still.trans s s1 s2 ka kb1)))
              (recur [vs s2] (exact (VsM.Still.trans s s1 s2 ka kb1)))
              (timeout [s2] (exact (VsM.Still.trans s s1 s2 ka kb1)))
              (noclaim [why s2] (exact (VsM.Still.trans s s1 s2 ka kb1)))
              (stuck [cls s2] (exact (VsM.Still.trans s s1 s2 ka kb1)))))))))
        (thrown [va s1] (exact ka))
        (recur [vs s1] (exact ka))
        (timeout [s1] (exact ka))
        (noclaim [why s1] (exact ka))
        (stuck [cls s1] (exact ka))))
    (theorem VsM.num2_cmp_still [want (=> VsM.Ord Bool), why (List Nat), va VsM.V, vb VsM.V, s VsM.S,
                                 hva (VsM.IsLong (VsM.S.heap s) va), hvb (VsM.IsLong (VsM.S.heap s) vb)]
      (VsM.Still s (VsM.Res.state (VsM.Res.sink (VsM.num2 (List.cons va (List.cons vb List.nil)) s (VsM.op.cmp want why)))))
      (cases hva (intro [i hi]
        (cases hvb (intro [j hj]
          (simp VsM.num2 VsM.args2)
          (rw hi) (rw hj)
          (simp VsM.Num.isNum)
          (have hc (exists [b Bool] (Eq (VsM.op.cmp want why (VsM.Num.long i) (VsM.Num.long j) s)
                                        (VsM.Res.ok (VsM.V.vbool b) s)))
            (exact (VsM.cmp_long want why i j s)))
          (cases hc (intro [b hb]
            (rw hb)
            (simp VsM.Res.sink)
            (exact (VsM.Still.refl s)))))))))
    (theorem VsM.OpTy2.still [p VsM.Prog, ih VsM.EvalFn, op VsM.Op, ta VsM.Ty, tb VsM.Ty, t VsM.Ty, r VsM.Row,
                              ho (VsM.OpTy2 op ta tb t r), va VsM.V, vb VsM.V, s VsM.S,
                              hva (VsM.ValTy (VsM.S.heap s) va ta), hvb (VsM.ValTy (VsM.S.heap s) vb tb)]
      (VsM.Still s (VsM.Res.state (VsM.Res.sink (VsM.prim p ih op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s op)))))
      (have hs (VsM.Still (VsM.S.tick s op)
                          (VsM.Res.state (VsM.Res.sink (VsM.prim p ih op (List.cons va (List.cons vb List.nil))
                                                                 (VsM.S.tick s op)))))
        (cases s
          (mk [H c tr]
            (cases ho
              (lt [r] (exact (VsM.num2_cmp_still VsM.Ord.isLt "lt" va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.lt) hva hvb)))
              (le [r] (exact (VsM.num2_cmp_still VsM.Ord.isLe "le" va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.le) hva hvb)))
              (gt [r] (exact (VsM.num2_cmp_still VsM.Ord.isGt "gt" va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.gt) hva hvb)))
              (ge [r] (exact (VsM.num2_cmp_still VsM.Ord.isGe "ge" va vb (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.ge) hva hvb)))
              (numEquals [r] (exact (VsM.num2_cmp_still VsM.Ord.isEq "num-equals" va vb
                                                        (VsM.S.tick (VsM.S.mk H c tr) VsM.Op.numEquals) hva hvb)))))))
      (exact (VsM.Still.trans s (VsM.S.tick s op)
               (VsM.Res.state (VsM.Res.sink (VsM.prim p ih op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s op))))
               (VsM.Still.tick s op) hs)))

    ;; VsM.ifNil_step for the still walk: the arms have no loop
    (theorem VsM.ifNil_still [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat]
      (forall [G VsM.Ctx, i Nat, t0 VsM.Ty, o VsM.Own, a VsM.E, b VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.WSA p g h sc j)
            (Eq (explicit VsM.nth (Prod VsM.Ty VsM.Own) G i) (Option.some (Prod.mk (VsM.Ty.nilOr t0) o)))
            (VsM.HasType p (VsM.ctxSet G i (Prod.mk t0 o)) a t r) (VsM.HasType p G b t r)
            (Eq (VsM.noLoop a) true) (Eq (VsM.noLoop b) true)
            (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.Still s (VsM.Res.state (VsM.ev p g h sc (Nat.succ j) env (VsM.E.if1 (VsM.E.loc i) a b) s)))))
      (cases j
        (zero (intro G i t0 o a b t r env s ih hi ha hb hna hnb he hh) (exact (VsM.Still.refl s)))
        (succ [k] (intro G i t0 o a b t r env s ih hi ha hb hna hnb he hh)
          (have hl (exists [v VsM.V] (And (Eq (VsM.nth env i) (Option.some v)) (VsM.ValTy (VsM.S.heap s) v (VsM.Ty.nilOr t0))))
            (exact (VsM.EnvTy.lookup (VsM.S.heap s) env G i (VsM.Ty.nilOr t0) o he hi)))
          (cases hl (intro [v hv2] (cases hv2 (intro [h1 h2]
            (have hc (Eq (VsM.ev p g h sc (Nat.succ k) env (VsM.E.loc i) s) (VsM.Res.ok v s))
              (simp VsM.ev VsM.step) (rw h1) (rfl))
            (change (VsM.Still s (VsM.Res.state
                                   (VsM.Res.bind (VsM.ev p g h sc (Nat.succ k) env (VsM.E.loc i) s)
                                                 (fun [w VsM.V, s1 VsM.S]
                                                   (if (VsM.truthy w) (VsM.ev p g h sc (Nat.succ k) env a s1)
                                                       (VsM.ev p g h sc (Nat.succ k) env b s1)))))))
            (rw hc)
            (change (VsM.Still s (VsM.Res.state (if (VsM.truthy v) (VsM.ev p g h sc (Nat.succ k) env a s)
                                                    (VsM.ev p g h sc (Nat.succ k) env b s)))))
            (have hb2 (Or (Eq (VsM.truthy v) true) (Eq (VsM.truthy v) false))
              (generalize (VsM.truthy v) tv) (cases tv (false (right) (rfl)) (true (left) (rfl))))
            (cases hb2
              (inl [ht1] (rw ht1)
                (exact (ih (VsM.ctxSet G i (Prod.mk t0 o)) a t r env s ha hna
                           (VsM.EnvTy.set (VsM.S.heap s) env G i v t0 o he h1
                                          (VsM.ValTy.narrow (VsM.S.heap s) v t0 h2 ht1))
                           hh)))
              (inr [hf1] (rw hf1) (exact (ih G b t r env s hb hnb he hh)))))))))))

    ;; a loop's scope, closed after a body that left the heap as the scope opened it, over lone values
    (theorem VsM.close.top [cs (List (Prod Nat VsM.Cell)), nx Nat, ep Nat, scs (List VsM.Scope), vs (List VsM.V), s1 VsM.S,
                            hh (Eq (VsM.S.heap s1) (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs))),
                            hl (VsM.LoneL (VsM.S.heap s1) vs), hok (VsM.HeapOk (VsM.S.heap s1))]
      (VsM.KeepOut s1 (VsM.closeScopeL s1 vs))
      (cases s1 (mk [H1 c1 tr1]
        (have hh2 (Eq H1 (VsM.Heap.mk cs nx ep (List.cons (VsM.Scope.mk List.nil List.nil) scs))) (exact hh))
        (have hl2 (VsM.LoneL H1 vs) (exact hl))
        (have hok2 (VsM.HeapOk H1) (exact hok))
        (clear hh) (clear hl) (clear hok)
        (subst hh2)
        (exact (VsM.close.out cs nx ep scs c1 tr1 vs hl2 hok2)))))
    (theorem VsM.close.still [s0 VsM.S, s1 VsM.S, vs (List VsM.V), hs (VsM.Still (VsM.pushScope s0) s1),
                              hl (VsM.LoneL (VsM.S.heap s1) vs), hok (VsM.HeapOk (VsM.S.heap s1))]
      (VsM.KeepOut s1 (VsM.closeScopeL s1 vs))
      (cases s0 (mk [H0 c0 tr0] (cases H0 (mk [cs nx ep scs]
        (cases hs (intro [hh hr]
          (exact (VsM.close.top cs nx ep scs vs s1 hh hl hok)))))))))

    ;; the walks at fuel 0: everything times out, a loop's pass in the scope it opened
    (theorem VsM.walk.zero [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched] (VsM.Walk p g h sc Nat.zero)
      (constructor)
      (next (intro G e t r env s ht he hh) (exact True.intro))
      (constructor)
      (next (intro G e t r env s ht hn he hh) (exact (VsM.Still.refl s)))
      (constructor)
      (next (intro G ts e t r env s ht he hh) (exact True.intro))
      (constructor)
      (next (intro G ts e t r env s ht he hh) (exact (VsM.Still.refl s)))
      (intro G ts body t r env vs s hty hs ht hth he hv hh)
      (exact (And.intro True.intro (VsM.push.out s))))

    ;; A at fuel j+1, from A and C at j
    (theorem VsM.walk.a [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat,
                         ih (VsM.WA p g h sc j), wc (VsM.WC p g h sc j)]
      (VsM.WA p g h sc (Nat.succ j))
      (intro G e t r env s ht he hh)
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
        (glob [G name v t r hn hv]
          (simp VsM.ev VsM.step)
          (rw hn)
          (exact (And.intro (hv (VsM.S.heap s)) (And.intro hh (VsM.HeapLe.refl (VsM.S.heap s))))))
        (throw1 [G e1 t1 t r h1 hth]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                         (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                         (VsM.Post t r (VsM.S.heap s) (VsM.Res.thrown v s1))))
            (intro v s1 hv hok hle)
            (exact (And.intro hth (And.intro hok hle))))
          (exact (VsM.Post.bind t1 t r (VsM.S.heap s) (VsM.ev p g h sc j env e1 s)
                    (fun [v VsM.V, s1 VsM.S] (VsM.Res.thrown v s1))
                    (ih G e1 t1 r env s h1 he hh) hk)))
        (evalf [G form r] (exact True.intro))
        (ifNil [G i t0 o a b t r hi ha hb]
          (exact (VsM.ifNil_step p g h sc (fun [t2 VsM.Ty, r2 VsM.Row, s2 VsM.S, res VsM.Res] (VsM.Post t2 r2 (VsM.S.heap s2) res))
                    (fun [t2 VsM.Ty, r2 VsM.Row, s2 VsM.S] True.intro) j G i t0 o a b t r env s ih hi ha hb he hh)))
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
                                   (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op (List.cons va (List.cons vb List.nil))
                                             (VsM.S.tick s2 op))))))
            (intro va vb s2 hva hvb hok hle)
            (exact (VsM.Post.mono t r (VsM.S.heap s) (VsM.S.heap s2)
                      (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s2 op)))
                      hle
                      (VsM.OpTy2.sound p (VsM.ev p g h sc j) op ta tb t r ho va vb s2 hva hvb hok))))
          (exact (VsM.Post.args2 (VsM.ev p g h sc j) env a b s ta tb t r
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op vs (VsM.S.tick s1 op))))
                    (ih G a ta r env s ha he hh) hb2 hk)))
        (loop1 [G inits body ts t r hi hb hs ht2 hth]
          (have hargs (VsM.PostL ts r (VsM.S.heap s) (VsM.evArgs (VsM.ev p g h sc j) env inits s))
            (exact (VsM.args_post p g h sc j ih inits G ts r env s hi he hh)))
          (change (VsM.Post t r (VsM.S.heap s)
                            (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc j) env inits s)
                                           (fun [vs (List VsM.V), s1 VsM.S] (VsM.evLoop (VsM.ev p g h sc j) env body vs s1)))))
          (revert hargs) (generalize (VsM.evArgs (VsM.ev p g h sc j) env inits s) q) (intro hargs)
          (cases q
            (ok [vs s1]
              (cases hargs (intro [hvs hr] (cases hr (intro [hok hl]
                (have hw (And (VsM.Post t r (VsM.S.heap s1) (VsM.evLoop (VsM.ev p g h sc j) env body vs s1))
                              (VsM.KeepOut s1 (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs s1))))
                  (exact (wc G ts body t r env vs s1 hb hs ht2 hth
                             (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hl env G he) hvs hok)))
                (cases hw (intro [hw1 hw2]
                  (exact (VsM.Post.mono t r (VsM.S.heap s) (VsM.S.heap s1)
                            (VsM.evLoop (VsM.ev p g h sc j) env body vs s1) hl hw1)))))))))
            (stop [res] (exact (VsM.PostS.post t r (VsM.S.heap s) res hargs)))))))

    ;; SA at fuel j+1, from A and SA at j: no loop, so no scope is opened and no block allocated
    (theorem VsM.walk.sa [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat,
                          wa (VsM.WA p g h sc j), ih (VsM.WSA p g h sc j)]
      (VsM.WSA p g h sc (Nat.succ j))
      (intro G e t r env s ht hn he hh)
      (cases ht
        (lit [G v t r hv] (exact (VsM.Still.refl s)))
        (loc [G i t o r hi]
          (simp VsM.ev VsM.step)
          (generalize (VsM.nth env i) ov)
          (cases ov (none (exact (VsM.Still.refl s))) (some [v] (exact (VsM.Still.refl s)))))
        (glob [G name v t r hn2 hv]
          (simp VsM.ev VsM.step)
          (rw hn2)
          (exact (VsM.Still.refl s)))
        (throw1 [G e1 t1 t r h1 hth]
          (have hn1 (Eq (VsM.noLoop e1) true) (exact hn))
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                         (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                         (VsM.Still s1 (VsM.Res.state (VsM.Res.thrown v s1)))))
            (intro v s1 hv hok hle)
            (exact (VsM.Still.refl s1)))
          (exact (VsM.Still.bind t1 r s (VsM.ev p g h sc j env e1 s)
                    (fun [v VsM.V, s1 VsM.S] (VsM.Res.thrown v s1))
                    (wa G e1 t1 r env s h1 he hh) (ih G e1 t1 r env s h1 hn1 he hh) hk)))
        (evalf [G form r] (exact (VsM.Still.refl s)))
        (ifNil [G i t0 o a b t r hi ha hb]
          (have hn2 (Eq (VsM.and (VsM.noLoop a) (VsM.noLoop b)) true) (exact hn))
          (have hn3 (And (Eq (VsM.noLoop a) true) (Eq (VsM.noLoop b) true))
            (exact (VsM.and_true (VsM.noLoop a) (VsM.noLoop b) hn2)))
          (cases hn3 (intro [hna hnb]
            (exact (VsM.ifNil_still p g h sc j G i t0 o a b t r env s ih hi ha hb hna hnb he hh)))))
        (let1 [G e1 body t1 o1 t r h1 h2]
          (have hn2 (And (Eq (VsM.noLoop e1) true) (Eq (VsM.noLoop body) true))
            (exact (VsM.and_true (VsM.noLoop e1) (VsM.noLoop body) hn)))
          (cases hn2 (intro [hn1 hnb]
            (have hk (forall [v VsM.V, s1 VsM.S]
                       (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                           (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                           (VsM.Still s1 (VsM.Res.state (VsM.ev p g h sc j (List.cons v env) body s1)))))
              (intro v s1 hv hok hle)
              (exact (ih (List.cons (Prod.mk t1 o1) G) body t r (List.cons v env) s1 h2 hnb
                         (And.intro hv (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he)) hok)))
            (exact (VsM.Still.bind t1 r s (VsM.ev p g h sc j env e1 s)
                      (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j (List.cons v env) body s1))
                      (wa G e1 t1 r env s h1 he hh) (ih G e1 t1 r env s h1 hn1 he hh) hk)))))
        (if1 [G c a b tc t r hc ha hb]
          (have hn2 (And (Eq (VsM.noLoop c) true) (Eq (VsM.and (VsM.noLoop a) (VsM.noLoop b)) true))
            (exact (VsM.and_true (VsM.noLoop c) (VsM.and (VsM.noLoop a) (VsM.noLoop b)) hn)))
          (cases hn2 (intro [hnc hnab]
            (have hn3 (And (Eq (VsM.noLoop a) true) (Eq (VsM.noLoop b) true))
              (exact (VsM.and_true (VsM.noLoop a) (VsM.noLoop b) hnab)))
            (cases hn3 (intro [hna hnb]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v tc) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.Still s1 (VsM.Res.state (if (VsM.truthy v) (VsM.ev p g h sc j env a s1)
                                                              (VsM.ev p g h sc j env b s1))))))
                (intro v s1 hv hok hle)
                (generalize (VsM.truthy v) tv)
                (cases tv
                  (false (exact (ih G b t r env s1 hb hnb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
                  (true (exact (ih G a t r env s1 ha hna (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))))
              (exact (VsM.Still.bind tc r s (VsM.ev p g h sc j env c s)
                        (fun [v VsM.V, s1 VsM.S]
                          (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))
                        (wa G c tc r env s hc he hh) (ih G c tc r env s hc hnc he hh) hk)))))))
        (seq2 [G a b ta t r ha hb]
          (have hn2 (And (Eq (VsM.noLoop a) true) (Eq (VsM.noLoop b) true))
            (exact (VsM.and_true (VsM.noLoop a) (VsM.noLoop b) hn)))
          (cases hn2 (intro [hna hnb]
            (have hk (forall [v VsM.V, s1 VsM.S]
                       (=> (VsM.ValTy (VsM.S.heap s1) v ta) (VsM.HeapOk (VsM.S.heap s1))
                           (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                           (VsM.Still s1 (VsM.Res.state (VsM.ev p g h sc j env b s1)))))
              (intro v s1 hv hok hle)
              (exact (ih G b t r env s1 hb hnb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
            (exact (VsM.Still.bind ta r s (VsM.ev p g h sc j env a s)
                      (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j env b s1))
                      (wa G a ta r env s ha he hh) (ih G a ta r env s ha hna he hh) hk)))))
        (prim2 [G op a b ta tb t r ho ha hb]
          (have hn2 (And (Eq (VsM.noLoop a) true) (Eq (VsM.and (VsM.noLoop b) true) true))
            (exact (VsM.and_true (VsM.noLoop a) (VsM.and (VsM.noLoop b) true) hn)))
          (cases hn2 (intro [hna hnb0]
            (have hn3 (And (Eq (VsM.noLoop b) true) (Eq true true)) (exact (VsM.and_true (VsM.noLoop b) true hnb0)))
            (cases hn3 (intro [hnb hx]
              (have hb2 (forall [s1 VsM.S]
                          (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                              (VsM.Post tb r (VsM.S.heap s1) (VsM.ev p g h sc j env b s1))))
                (intro s1 hok hle)
                (exact (wa G b tb r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (have kb2 (forall [s1 VsM.S]
                          (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                              (VsM.Still s1 (VsM.Res.state (VsM.ev p g h sc j env b s1)))))
                (intro s1 hok hle)
                (exact (ih G b tb r env s1 hb hnb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (have hk (forall [va VsM.V, vb VsM.V, s2 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s2) va ta) (VsM.ValTy (VsM.S.heap s2) vb tb)
                             (VsM.HeapOk (VsM.S.heap s2)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
                             (VsM.Still s2 (VsM.Res.state
                                             (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op
                                                                     (List.cons va (List.cons vb List.nil))
                                                                     (VsM.S.tick s2 op)))))))
                (intro va vb s2 hva hvb hok hle)
                (exact (VsM.OpTy2.still p (VsM.ev p g h sc j) op ta tb t r ho va vb s2 hva hvb)))
              (exact (VsM.Still.args2 (VsM.ev p g h sc j) env a b s ta tb r
                        (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op vs (VsM.S.tick s1 op))))
                        (wa G a ta r env s ha he hh) (ih G a ta r env s ha hna he hh) hb2 kb2 hk)))))))
        (loop1 [G inits body ts t r hi hb hs ht2 hth]
          (have hx (Eq false true) (exact hn))
          (discriminate hx))))

    ;; B at fuel j+1, from A and B at j and A at j+1
    (theorem VsM.walk.b [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat,
                         wa (VsM.WA p g h sc j), ih (VsM.WB p g h sc j), wa1 (VsM.WA p g h sc (Nat.succ j))]
      (VsM.WB p g h sc (Nat.succ j))
      (intro G ts e t r env s hty he hh)
      (cases hty
        (embed [G ts e t r h1 hn]
          (exact (VsM.Post.postB ts t r (VsM.S.heap s) (VsM.ev p g h sc (Nat.succ j) env e s) (wa1 G e t r env s h1 he hh))))
        (recur [G ts args t r h1 hn]
          (have hargs (VsM.PostL ts r (VsM.S.heap s) (VsM.evArgs (VsM.ev p g h sc j) env args s))
            (exact (VsM.args_post p g h sc j wa args G ts r env s h1 he hh)))
          (change (VsM.PostB ts t r (VsM.S.heap s)
                             (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc j) env args s)
                                            (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.recur vs s1)))))
          (revert hargs) (generalize (VsM.evArgs (VsM.ev p g h sc j) env args s) q) (intro hargs)
          (cases q
            (ok [vs s1] (exact hargs))
            (stop [res] (exact (VsM.PostS.postB ts t r (VsM.S.heap s) res hargs)))))
        (let1 [G ts e1 body t1 o1 t r h1 hn h2]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                         (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                         (VsM.PostB ts t r (VsM.S.heap s) (VsM.ev p g h sc j (List.cons v env) body s1))))
            (intro v s1 hv hok hle)
            (exact (VsM.PostB.mono ts t r (VsM.S.heap s) (VsM.S.heap s1)
                      (VsM.ev p g h sc j (List.cons v env) body s1) hle
                      (ih (List.cons (Prod.mk t1 o1) G) ts body t r (List.cons v env) s1 h2
                          (And.intro hv (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he)) hok))))
          (exact (VsM.PostB.bind t1 ts t r (VsM.S.heap s) (VsM.ev p g h sc j env e1 s)
                    (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j (List.cons v env) body s1))
                    (wa G e1 t1 r env s h1 he hh) hk)))
        (if1 [G ts c a b tc t r hc hn ha hb]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (VsM.ValTy (VsM.S.heap s1) v tc) (VsM.HeapOk (VsM.S.heap s1))
                         (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                         (VsM.PostB ts t r (VsM.S.heap s)
                                    (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))))
            (intro v s1 hv hok hle)
            (generalize (VsM.truthy v) tv)
            (cases tv
              (false (exact (VsM.PostB.mono ts t r (VsM.S.heap s) (VsM.S.heap s1) (VsM.ev p g h sc j env b s1) hle
                               (ih G ts b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok))))
              (true (exact (VsM.PostB.mono ts t r (VsM.S.heap s) (VsM.S.heap s1) (VsM.ev p g h sc j env a s1) hle
                              (ih G ts a t r env s1 ha (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok))))))
          (exact (VsM.PostB.bind tc ts t r (VsM.S.heap s) (VsM.ev p g h sc j env c s)
                    (fun [v VsM.V, s1 VsM.S]
                      (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))
                    (wa G c tc r env s hc he hh) hk)))
        (seq2 [G ts a b ta t r ha hn hb]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (VsM.ValTy (VsM.S.heap s1) v ta) (VsM.HeapOk (VsM.S.heap s1))
                         (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                         (VsM.PostB ts t r (VsM.S.heap s) (VsM.ev p g h sc j env b s1))))
            (intro v s1 hv hok hle)
            (exact (VsM.PostB.mono ts t r (VsM.S.heap s) (VsM.S.heap s1) (VsM.ev p g h sc j env b s1) hle
                      (ih G ts b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok))))
          (exact (VsM.PostB.bind ta ts t r (VsM.S.heap s) (VsM.ev p g h sc j env a s)
                    (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j env b s1))
                    (wa G a ta r env s ha he hh) hk)))))

    ;; SB at fuel j+1, from A, SA and SB at j and SA at j+1
    (theorem VsM.walk.sb [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat,
                          wa (VsM.WA p g h sc j), wsa (VsM.WSA p g h sc j), ih (VsM.WSB p g h sc j),
                          wsa1 (VsM.WSA p g h sc (Nat.succ j))]
      (VsM.WSB p g h sc (Nat.succ j))
      (intro G ts e t r env s hty he hh)
      (cases hty
        (embed [G ts e t r h1 hn] (exact (wsa1 G e t r env s h1 hn he hh)))
        (recur [G ts args t r h1 hn]
          (have hst (VsM.Still s (VsM.ResL.state (VsM.evArgs (VsM.ev p g h sc j) env args s)))
            (exact (VsM.args_rel p g h sc j VsM.Still VsM.noLoop VsM.Still.refl VsM.Still.trans wa wsa args
                                 G ts r env s h1 (VsM.allE_noLoop args hn) he hh)))
          (change (VsM.Still s (VsM.Res.state (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc j) env args s)
                                                             (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.recur vs s1))))))
          (revert hst) (generalize (VsM.evArgs (VsM.ev p g h sc j) env args s) q) (intro hst)
          (cases q (ok [vs s1] (exact hst)) (stop [res] (exact hst))))
        (let1 [G ts e1 body t1 o1 t r h1 hn h2]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                         (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                         (VsM.Still s1 (VsM.Res.state (VsM.ev p g h sc j (List.cons v env) body s1)))))
            (intro v s1 hv hok hle)
            (exact (ih (List.cons (Prod.mk t1 o1) G) ts body t r (List.cons v env) s1 h2
                       (And.intro hv (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he)) hok)))
          (exact (VsM.Still.bind t1 r s (VsM.ev p g h sc j env e1 s)
                    (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j (List.cons v env) body s1))
                    (wa G e1 t1 r env s h1 he hh) (wsa G e1 t1 r env s h1 hn he hh) hk)))
        (if1 [G ts c a b tc t r hc hn ha hb]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (VsM.ValTy (VsM.S.heap s1) v tc) (VsM.HeapOk (VsM.S.heap s1))
                         (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                         (VsM.Still s1 (VsM.Res.state (if (VsM.truthy v) (VsM.ev p g h sc j env a s1)
                                                          (VsM.ev p g h sc j env b s1))))))
            (intro v s1 hv hok hle)
            (generalize (VsM.truthy v) tv)
            (cases tv
              (false (exact (ih G ts b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (true (exact (ih G ts a t r env s1 ha (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))))
          (exact (VsM.Still.bind tc r s (VsM.ev p g h sc j env c s)
                    (fun [v VsM.V, s1 VsM.S]
                      (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))
                    (wa G c tc r env s hc he hh) (wsa G c tc r env s hc hn he hh) hk)))
        (seq2 [G ts a b ta t r ha hn hb]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (VsM.ValTy (VsM.S.heap s1) v ta) (VsM.HeapOk (VsM.S.heap s1))
                         (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                         (VsM.Still s1 (VsM.Res.state (VsM.ev p g h sc j env b s1)))))
            (intro v s1 hv hok hle)
            (exact (ih G ts b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
          (exact (VsM.Still.bind ta r s (VsM.ev p g h sc j env a s)
                    (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j env b s1))
                    (wa G a ta r env s ha he hh) (wsa G a ta r env s ha hn he hh) hk)))))

    ;; C at fuel j+1, from C at j and B and SB at j+1: the body runs in a scope of its own over the loop's values;
    ;; it leaves the heap as the scope opened it, so the close keeps its value (or the recur's) and frees nothing, and
    ;; a recur runs the loop again over literals
    (theorem VsM.walk.c [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat,
                         ih (VsM.WC p g h sc j), wb1 (VsM.WB p g h sc (Nat.succ j)), wsb1 (VsM.WSB p g h sc (Nat.succ j))]
      (VsM.WC p g h sc (Nat.succ j))
      (intro G ts body t r env vs s hty hs ht hth he hv hh)
      (have hpo (VsM.KeepOut s (VsM.pushScope s)) (exact (VsM.push.out s)))
      (have hle0 (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap (VsM.pushScope s))) (exact (VsM.KeepOut.le s (VsM.pushScope s) hpo)))
      (have hok0 (VsM.HeapOk (VsM.S.heap (VsM.pushScope s))) (exact (VsM.KeepOut.ok s (VsM.pushScope s) hpo hh)))
      (have he0 (VsM.EnvTy (VsM.S.heap (VsM.pushScope s)) (VsM.revAppend vs env) (VsM.ctxOf ts G))
        (exact (VsM.envTy_rev (VsM.S.heap (VsM.pushScope s)) vs ts env G
                 (VsM.ValTys.mono (VsM.S.heap s) (VsM.S.heap (VsM.pushScope s)) hle0 vs ts hv)
                 (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap (VsM.pushScope s)) hle0 env G he))))
      (have hpb (VsM.PostB ts t r (VsM.S.heap (VsM.pushScope s))
                           (VsM.ev p g h sc (Nat.succ j) (VsM.revAppend vs env) body (VsM.pushScope s)))
        (exact (wb1 (VsM.ctxOf ts G) ts body t r (VsM.revAppend vs env) (VsM.pushScope s) hty he0 hok0)))
      (have hsb (VsM.Still (VsM.pushScope s)
                           (VsM.Res.state (VsM.ev p g h sc (Nat.succ j) (VsM.revAppend vs env) body (VsM.pushScope s))))
        (exact (wsb1 (VsM.ctxOf ts G) ts body t r (VsM.revAppend vs env) (VsM.pushScope s) hty he0 hok0)))
      (simp VsM.evLoop)
      (revert hpb) (generalize (VsM.ev p g h sc (Nat.succ j) (VsM.revAppend vs env) body (VsM.pushScope s)) rb)
      (intro hpb hsb)
      (cases rb
        (ok [v s1]
          (cases hpb (intro [hv1 hr1] (cases hr1 (intro [hok1 hl1]
            (have hlone (VsM.LoneL (VsM.S.heap s1) (List.cons v List.nil))
              (exact (And.intro (VsM.lone_of_scalar (VsM.S.heap s1) v t hv1 ht) True.intro)))
            (have hc1 (VsM.KeepOut s1 (VsM.closeScopeL s1 (List.cons v List.nil)))
              (exact (VsM.close.still s s1 (List.cons v List.nil) hsb hlone hok1)))
            (have hs1 (VsM.KeepOut s s1)
              (exact (VsM.KeepOut.trans s (VsM.pushScope s) s1 hpo (VsM.Still.out (VsM.pushScope s) s1 hsb))))
            (have hall (VsM.KeepOut s (VsM.closeScopeL s1 (List.cons v List.nil)))
              (exact (VsM.KeepOut.trans s s1 (VsM.closeScopeL s1 (List.cons v List.nil)) hs1 hc1)))
            (exact (And.intro
                     (And.intro (VsM.ValTy.mono (VsM.S.heap s1) (VsM.S.heap (VsM.closeScopeL s1 (List.cons v List.nil))) v t
                                                (VsM.KeepOut.le s1 (VsM.closeScopeL s1 (List.cons v List.nil)) hc1) hv1)
                                (And.intro (VsM.KeepOut.ok s (VsM.closeScopeL s1 (List.cons v List.nil)) hall hh)
                                           (VsM.KeepOut.le s (VsM.closeScopeL s1 (List.cons v List.nil)) hall)))
                     hall)))))))
        (thrown [v s1]
          (exfalso)
          (cases hpb (intro [hth1 hr1]
            (have hx (Eq false true) (rw (<- hth)) (exact hth1))
            (discriminate hx))))
        (recur [vs1 s1]
          (cases hpb (intro [hvs1 hr1] (cases hr1 (intro [hok1 hl1]
            (have hlone (VsM.LoneL (VsM.S.heap s1) vs1) (exact (VsM.loneL_of (VsM.S.heap s1) vs1 ts hvs1 hs)))
            (have hc1 (VsM.KeepOut s1 (VsM.closeScopeL s1 vs1)) (exact (VsM.close.still s s1 vs1 hsb hlone hok1)))
            (have hs1 (VsM.KeepOut s s1)
              (exact (VsM.KeepOut.trans s (VsM.pushScope s) s1 hpo (VsM.Still.out (VsM.pushScope s) s1 hsb))))
            (have hs3 (VsM.KeepOut s (VsM.closeScopeL s1 vs1))
              (exact (VsM.KeepOut.trans s s1 (VsM.closeScopeL s1 vs1) hs1 hc1)))
            (have hok3 (VsM.HeapOk (VsM.S.heap (VsM.closeScopeL s1 vs1)))
              (exact (VsM.KeepOut.ok s (VsM.closeScopeL s1 vs1) hs3 hh)))
            (have hle3 (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap (VsM.closeScopeL s1 vs1)))
              (exact (VsM.KeepOut.le s (VsM.closeScopeL s1 vs1) hs3)))
            (have hvs3 (VsM.ValTys (VsM.S.heap (VsM.closeScopeL s1 vs1)) vs1 ts)
              (exact (VsM.ValTys.mono (VsM.S.heap s1) (VsM.S.heap (VsM.closeScopeL s1 vs1))
                                      (VsM.KeepOut.le s1 (VsM.closeScopeL s1 vs1) hc1) vs1 ts hvs1)))
            (have he3 (VsM.EnvTy (VsM.S.heap (VsM.closeScopeL s1 vs1)) env G)
              (exact (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap (VsM.closeScopeL s1 vs1)) hle3 env G he)))
            (change (And (VsM.Post t r (VsM.S.heap s)
                                   (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc j) env (VsM.lits vs1) (VsM.closeScopeL s1 vs1))
                                                  (fun [vs2 (List VsM.V), s4 VsM.S]
                                                    (VsM.evLoop (VsM.ev p g h sc j) env body vs2 s4))))
                         (VsM.KeepOut s (VsM.Res.state
                                          (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc j) env (VsM.lits vs1)
                                                                     (VsM.closeScopeL s1 vs1))
                                                         (fun [vs2 (List VsM.V), s4 VsM.S]
                                                           (VsM.evLoop (VsM.ev p g h sc j) env body vs2 s4)))))))
            (have hlc (Or (Eq (VsM.evArgs (VsM.ev p g h sc j) env (VsM.lits vs1) (VsM.closeScopeL s1 vs1))
                              (VsM.ResL.ok vs1 (VsM.closeScopeL s1 vs1)))
                          (Eq (VsM.evArgs (VsM.ev p g h sc j) env (VsM.lits vs1) (VsM.closeScopeL s1 vs1))
                              (VsM.ResL.stop (VsM.Res.timeout (VsM.closeScopeL s1 vs1)))))
              (exact (VsM.evArgs_lits_cases p g h sc j env vs1 (VsM.closeScopeL s1 vs1))))
            (cases hlc
              (inl [hq] (rw hq)
                (have hw (And (VsM.Post t r (VsM.S.heap (VsM.closeScopeL s1 vs1))
                                        (VsM.evLoop (VsM.ev p g h sc j) env body vs1 (VsM.closeScopeL s1 vs1)))
                              (VsM.KeepOut (VsM.closeScopeL s1 vs1)
                                           (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs1
                                                                      (VsM.closeScopeL s1 vs1)))))
                  (exact (ih G ts body t r env vs1 (VsM.closeScopeL s1 vs1) hty hs ht hth he3 hvs3 hok3)))
                (cases hw (intro [hw1 hw2]
                  (exact (And.intro
                           (VsM.Post.mono t r (VsM.S.heap s) (VsM.S.heap (VsM.closeScopeL s1 vs1))
                                          (VsM.evLoop (VsM.ev p g h sc j) env body vs1 (VsM.closeScopeL s1 vs1)) hle3 hw1)
                           (VsM.KeepOut.trans s (VsM.closeScopeL s1 vs1)
                                              (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs1
                                                                         (VsM.closeScopeL s1 vs1)))
                                              hs3 hw2))))))
              (inr [hq] (rw hq) (exact (And.intro True.intro hs3)))))))))
        (timeout [s1]
          (exact (And.intro True.intro
                   (VsM.KeepOut.trans s (VsM.pushScope s) s1 hpo (VsM.Still.out (VsM.pushScope s) s1 hsb)))))
        (noclaim [why s1]
          (exact (And.intro True.intro
                   (VsM.KeepOut.trans s (VsM.pushScope s) s1 hpo (VsM.Still.out (VsM.pushScope s) s1 hsb)))))
        (stuck [cls s1] (exfalso) (exact hpb))))

    ;; the five walks, at every fuel
    (theorem VsM.sound_walk [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat] (VsM.Walk p g h sc n)
      (induction n
        (zero (exact (VsM.walk.zero p g h sc)))
        (succ [j ih]
          (cases ih (intro [wa w1] (cases w1 (intro [wsa w2] (cases w2 (intro [wb w3] (cases w3 (intro [wsb wc]
            (have wa1 (VsM.WA p g h sc (Nat.succ j)) (exact (VsM.walk.a p g h sc j wa wc)))
            (have wsa1 (VsM.WSA p g h sc (Nat.succ j)) (exact (VsM.walk.sa p g h sc j wa wsa)))
            (have wb1 (VsM.WB p g h sc (Nat.succ j)) (exact (VsM.walk.b p g h sc j wa wb wa1)))
            (have wsb1 (VsM.WSB p g h sc (Nat.succ j)) (exact (VsM.walk.sb p g h sc j wa wsa wsb wsa1)))
            (exact (And.intro wa1
                     (And.intro wsa1 (And.intro wb1 (And.intro wsb1 (VsM.walk.c p g h sc j wc wb1 wsb1)))))))))))))))))

    (theorem VsM.sound_ev [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, hp (VsM.ProgOk p), n Nat]
      (forall [G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasType p G e t r) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.Post t r (VsM.S.heap s) (VsM.ev p g h sc n env e s))))
      (have hw (VsM.Walk p g h sc n) (exact (VsM.sound_walk p g h sc n)))
      (cases hw (intro [wa w1] (exact wa))))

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
    ;; what groups 2 and 5 need of a run, from the state s0 it was given to the state s it ends in: no cell appears,
    ;; the tally's invariant holds on if it held, and the trace stays plain if it was
    (def VsM.Ext [s0 VsM.S, s VsM.S] Prop
      (And (forall [l Nat] (=> (Eq (VsM.Heap.cell (VsM.S.heap s0) l) (the (Option VsM.Cell) Option.none))
                               (Eq (VsM.Heap.cell (VsM.S.heap s) l) (the (Option VsM.Cell) Option.none))))
           (And (=> (VsM.TallyInv (VsM.S.heap s0)) (VsM.TallyInv (VsM.S.heap s)))
                (=> (Eq (VsM.allPlain (VsM.S.trace s0)) true) (Eq (VsM.allPlain (VsM.S.trace s)) true)))))
    (def VsM.Keeps [s0 VsM.S, res VsM.Res] Prop (VsM.Ext s0 (VsM.Res.state res)))

    (theorem VsM.Ext.refl [s VsM.S] (VsM.Ext s s)
      (constructor)
      (next (intro l hl) (exact hl))
      (next (constructor) (next (intro hi) (exact hi)) (next (intro hp) (exact hp))))
    (theorem VsM.Ext.trans [s1 VsM.S, s2 VsM.S, s3 VsM.S, h12 (VsM.Ext s1 s2), h23 (VsM.Ext s2 s3)] (VsM.Ext s1 s3)
      (cases h12 (intro [ha hr12]
        (cases hr12 (intro [hb hc]
          (cases h23 (intro [hd hr23]
            (cases hr23 (intro [he hf]
              (constructor)
              (next (intro l hl) (exact (hd l (ha l hl))))
              (next (constructor)
                    (next (intro hi) (exact (he (hb hi))))
                    (next (intro hp) (exact (hf (hc hp))))))))))))))
    ;; what a loop's pass keeps out, group 2 keeps
    (theorem VsM.KeepOut.ext [s VsM.S, s2 VsM.S, h (VsM.KeepOut s s2)] (VsM.Ext s s2)
      (cases h (intro [a r] (cases r (intro [b q] (cases q (intro [c w] (cases w (intro [d x] (cases x (intro [e f]
        (constructor) (next (exact b)) (constructor) (next (exact d)) (exact e))))))))))))
    (theorem VsM.tick.ext [s VsM.S, o VsM.Op] (VsM.Ext s (VsM.S.tick s o))
      (cases s (mk [H c tr]
        (constructor)
        (next (intro l hl) (exact hl))
        (next (constructor) (next (intro hi) (exact hi)) (next (intro hp) (exact hp))))))

    ;; a plain trace frees nothing, so no location is dead and nothing is held after its free
    (theorem VsM.plain_nfwh [tr (List VsM.Ev)]
      (=> (Eq (VsM.allPlain tr) true) (Eq (VsM.nfwh tr List.nil) true))
      (induction tr
        (nil (intro hp) (rfl))
        (cons [ev t ih] (intro hp)
          (have hs (And (Eq (VsM.Ev.plain ev) true) (Eq (VsM.allPlain t) true))
            (exact (VsM.and_true (VsM.Ev.plain ev) (VsM.allPlain t) hp)))
          (cases hs (intro [he ht]
            (cases ev
              (alloc [l c] (exact (ih ht)))
              (hold [l] (exact (ih ht)))
              (drop [l] (exact (ih ht)))
              (queue [l ep] (exact (ih ht)))
              (free [l c] (discriminate he))
              (scopeOpen [d] (exact (ih ht)))
              (scopeClose [d] (exact (ih ht)))
              (casWon [l ep] (exact (ih ht)))
              (host [cap op args] (discriminate he))
              (evalIn [ceiling] (discriminate he))))))))
    ;; a plain event is within every grant, and so is a plain trace
    (theorem VsM.plain_evWithin [g VsM.Grant, ev VsM.Ev, h (Eq (VsM.Ev.plain ev) true)] (Eq (VsM.evWithin g ev) true)
      (cases ev
        (alloc [l c] (rfl))
        (hold [l] (rfl))
        (drop [l] (rfl))
        (queue [l ep] (rfl))
        (free [l c] (discriminate h))
        (scopeOpen [d] (rfl))
        (scopeClose [d] (rfl))
        (casWon [l ep] (rfl))
        (host [cap op args] (discriminate h))
        (evalIn [ceiling] (discriminate h))))
    (theorem VsM.plain_within [g VsM.Grant, tr (List VsM.Ev)]
      (=> (Eq (VsM.allPlain tr) true) (Eq (VsM.traceWithin g tr) true))
      (induction tr
        (nil (intro hp) (rfl))
        (cons [ev t ih] (intro hp)
          (have hs (And (Eq (VsM.Ev.plain ev) true) (Eq (VsM.allPlain t) true))
            (exact (VsM.and_true (VsM.Ev.plain ev) (VsM.allPlain t) hp)))
          (cases hs (intro [he ht]
            (exact (VsM.true_and (VsM.evWithin g ev) (VsM.traceWithin g t) (VsM.plain_evWithin g ev he) (ih ht))))))))
    ;; an answer's trace is the state's, reversed: a reversed plain trace is plain
    (theorem VsM.allPlain_revAppend [xs (List VsM.Ev)]
      (forall [acc (List VsM.Ev)]
        (=> (Eq (VsM.allPlain xs) true) (Eq (VsM.allPlain acc) true) (Eq (VsM.allPlain (VsM.revAppend xs acc)) true)))
      (induction xs
        (nil (intro acc hx ha) (exact ha))
        (cons [ev t ih] (intro acc hx ha)
          (have hs (And (Eq (VsM.Ev.plain ev) true) (Eq (VsM.allPlain t) true))
            (exact (VsM.and_true (VsM.Ev.plain ev) (VsM.allPlain t) hx)))
          (cases hs (intro [he ht]
            (exact (ih (List.cons ev acc) ht (VsM.true_and (VsM.Ev.plain ev) (VsM.allPlain acc) he ha))))))))
    (theorem VsM.allPlain_rev [tr (List VsM.Ev), h (Eq (VsM.allPlain tr) true)] (Eq (VsM.allPlain (VsM.rev tr)) true)
      (have h0 (Eq (VsM.allPlain (the (List VsM.Ev) List.nil)) true) (rfl))
      (exact (VsM.allPlain_revAppend tr List.nil h h0)))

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
      (VsM.Keeps s (VsM.Res.sink (VsM.num2 (List.cons va (List.cons vb List.nil)) s (VsM.op.cmp want why))))
      (cases hva (intro [i hi]
        (cases hvb (intro [j hj]
          (simp VsM.num2 VsM.args2)
          (rw hi) (rw hj)
          (simp VsM.Num.isNum)
          (have hc (exists [b Bool] (Eq (VsM.op.cmp want why (VsM.Num.long i) (VsM.Num.long j) s)
                                        (VsM.Res.ok (VsM.V.vbool b) s)))
            (exact (VsM.cmp_long want why i j s)))
          (cases hc (intro [b hb]
            (rw hb)
            (simp VsM.Res.sink)
            (exact (VsM.Ext.refl s)))))))))

    (theorem VsM.OpTy2.keeps [p VsM.Prog, ih VsM.EvalFn, op VsM.Op, ta VsM.Ty, tb VsM.Ty, t VsM.Ty, r VsM.Row,
                              ho (VsM.OpTy2 op ta tb t r), va VsM.V, vb VsM.V, s VsM.S,
                              hva (VsM.ValTy (VsM.S.heap s) va ta), hvb (VsM.ValTy (VsM.S.heap s) vb tb)]
      (VsM.Keeps s (VsM.Res.sink (VsM.prim p ih op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s op))))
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
            (glob [G name v t r hn hv]
              (simp VsM.ev VsM.step)
              (rw hn)
              (exact (VsM.Ext.refl s)))
            (throw1 [G e1 t1 t r h1 hth]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.Keeps s1 (VsM.Res.thrown v s1))))
                (intro v s1 hv hok hle)
                (exact (VsM.Ext.refl s1)))
              (exact (VsM.Keeps.bind t1 r s (VsM.ev p g h sc j env e1 s)
                        (fun [v VsM.V, s1 VsM.S] (VsM.Res.thrown v s1))
                        (VsM.sound_ev p g h sc hp j G e1 t1 r env s h1 he hh)
                        (ih G e1 t1 r env s h1 he hh) hk)))
            (evalf [G form r] (exact (VsM.Ext.refl s)))
            (ifNil [G i t0 o a b t r hi ha hb]
              (exact (VsM.ifNil_step p g h sc (fun [t2 VsM.Ty, r2 VsM.Row, s2 VsM.S, res VsM.Res] (VsM.Keeps s2 res))
                        (fun [t2 VsM.Ty, r2 VsM.Row, s2 VsM.S] (VsM.Ext.refl s2)) j G i t0 o a b t r env s ih hi ha hb he hh)))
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
                             (VsM.Keeps s2 (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op (List.cons va (List.cons vb List.nil))
                                                     (VsM.S.tick s2 op))))))
                (intro va vb s2 hva hvb hok hle)
                (exact (VsM.OpTy2.keeps p (VsM.ev p g h sc j) op ta tb t r ho va vb s2 hva hvb)))
              (exact (VsM.Keeps.args2 (VsM.ev p g h sc j) env a b s ta tb r
                        (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op vs (VsM.S.tick s1 op))))
                        (VsM.sound_ev p g h sc hp j G a ta r env s ha he hh)
                        (ih G a ta r env s ha he hh) hb2 kb2 hk)))
            (loop1 [G inits body ts t r hi hb hs ht hth]
              (have hw (VsM.Walk p g h sc j) (exact (VsM.sound_walk p g h sc j)))
              (cases hw (intro [wa w1] (cases w1 (intro [wsa w2] (cases w2 (intro [wb w3] (cases w3 (intro [wsb wc]
                (have hq (forall [G2 VsM.Ctx, e2 VsM.E, t2 VsM.Ty, r2 VsM.Row, env2 (List VsM.V), s2 VsM.S]
                           (=> (VsM.HasType p G2 e2 t2 r2) (Eq (VsM.anyE e2) true) (VsM.EnvTy (VsM.S.heap s2) env2 G2)
                               (VsM.HeapOk (VsM.S.heap s2)) (VsM.Ext s2 (VsM.Res.state (VsM.ev p g h sc j env2 e2 s2)))))
                  (intro G2 e2 t2 r2 env2 s2 ht2 hf2 he2 hh2) (exact (ih G2 e2 t2 r2 env2 s2 ht2 he2 hh2)))
                (have hrel (VsM.Ext s (VsM.ResL.state (VsM.evArgs (VsM.ev p g h sc j) env inits s)))
                  (exact (VsM.args_rel p g h sc j VsM.Ext VsM.anyE VsM.Ext.refl VsM.Ext.trans wa hq inits
                                       G ts r env s hi (VsM.allE_any inits) he hh)))
                (have hargs (VsM.PostL ts r (VsM.S.heap s) (VsM.evArgs (VsM.ev p g h sc j) env inits s))
                  (exact (VsM.args_post p g h sc j wa inits G ts r env s hi he hh)))
                (change (VsM.Keeps s (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc j) env inits s)
                                                (fun [vs (List VsM.V), s1 VsM.S] (VsM.evLoop (VsM.ev p g h sc j) env body vs s1)))))
                (revert hrel) (generalize (VsM.evArgs (VsM.ev p g h sc j) env inits s) q) (intro hrel hargs)
                (cases q
                  (ok [vs s1]
                    (cases hargs (intro [hvs hr] (cases hr (intro [hok hl]
                      (have hc (And (VsM.Post t r (VsM.S.heap s1) (VsM.evLoop (VsM.ev p g h sc j) env body vs s1))
                                    (VsM.KeepOut s1 (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs s1))))
                        (exact (wc G ts body t r env vs s1 hb hs ht hth
                                   (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hl env G he) hvs hok)))
                      (cases hc (intro [hc1 hc2]
                        (exact (VsM.Ext.trans s s1 (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs s1)) hrel
                                 (VsM.KeepOut.ext s1 (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs s1)) hc2))))))))))
                  (stop [res] (exact hrel))))))))))))))))

    ;; ── group 4 over HasType as it stands: what one evaluation does to the cost's blocks ──────────────────────────────
    ;; the blocks allocated, by class, and the live count (VsM.CExt) are the state's s0's
    (def VsM.CKeeps [s0 VsM.S, res VsM.Res] Prop (VsM.CExt s0 (VsM.Res.state res)))

    (theorem VsM.CKeeps.bind [t1 VsM.Ty, r VsM.Row, s0 VsM.S, res VsM.Res, k (=> VsM.V VsM.S VsM.Res),
                             hp (VsM.Post t1 r (VsM.S.heap s0) res), h (VsM.CKeeps s0 res),
                             hk (forall [v VsM.V, s1 VsM.S]
                                  (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                                      (VsM.HeapLe (VsM.S.heap s0) (VsM.S.heap s1))
                                      (VsM.CKeeps s1 (k v s1))))]
      (VsM.CKeeps s0 (VsM.Res.bind res k))
      (cases res
        (ok [v s] (cases hp (intro [hv hr] (cases hr (intro [hok hl]
          (exact (VsM.CExt.trans s0 s (VsM.Res.state (k v s)) h (hk v s hv hok hl))))))))
        (thrown [v s] (exact h))
        (recur [vs s] (exact h))
        (timeout [s] (exact h))
        (noclaim [why s] (exact h))
        (stuck [cls s] (exact h))))

    (theorem VsM.CKeeps.args2
      [ih VsM.EvalFn, env (List VsM.V), a VsM.E, b VsM.E, s VsM.S, ta VsM.Ty, tb VsM.Ty, r VsM.Row,
       k (=> (List VsM.V) VsM.S VsM.Res),
       pa (VsM.Post ta r (VsM.S.heap s) (ih env a s)), ka (VsM.CKeeps s (ih env a s)),
       hb (forall [s1 VsM.S] (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                                  (VsM.Post tb r (VsM.S.heap s1) (ih env b s1)))),
       kb (forall [s1 VsM.S] (=> (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                                  (VsM.CKeeps s1 (ih env b s1)))),
       hk (forall [va VsM.V, vb VsM.V, s2 VsM.S]
            (=> (VsM.ValTy (VsM.S.heap s2) va ta) (VsM.ValTy (VsM.S.heap s2) vb tb)
                (VsM.HeapOk (VsM.S.heap s2)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
                (VsM.CKeeps s2 (k (List.cons va (List.cons vb List.nil)) s2))))]
      (VsM.CKeeps s (VsM.ResL.bind (VsM.evArgs ih env (VsM.Es.econs a (VsM.Es.econs b VsM.Es.enil)) s) k))
      (simp VsM.evArgs VsM.ResL.bind)
      (revert pa) (generalize (ih env a s) ra) (intro pa ka hb kb hk)
      (cases ra
        (ok [va s1]
          (cases pa (intro [hva hr] (cases hr (intro [hok1 hle1]
            (simp)
            (have hb1 (VsM.Post tb r (VsM.S.heap s1) (ih env b s1)) (exact (hb s1 hok1 hle1)))
            (have kb1 (VsM.CKeeps s1 (ih env b s1)) (exact (kb s1 hok1 hle1)))
            (revert hb1) (generalize (ih env b s1) rb) (intro hb1 kb1)
            (cases rb
              (ok [vb s2]
                (cases hb1 (intro [hvb hr2] (cases hr2 (intro [hok2 hle2]
                  (exact (VsM.CExt.trans s s1 (VsM.Res.state (k (List.cons va (List.cons vb List.nil)) s2)) ka
                           (VsM.CExt.trans s1 s2 (VsM.Res.state (k (List.cons va (List.cons vb List.nil)) s2)) kb1
                             (hk va vb s2 (VsM.ValTy.mono (VsM.S.heap s1) (VsM.S.heap s2) va ta hle2 hva) hvb hok2
                                 (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap s2) hle1 hle2))))))))))
              (thrown [vb s2] (exact (VsM.CExt.trans s s1 s2 ka kb1)))
              (recur [vs s2] (exact (VsM.CExt.trans s s1 s2 ka kb1)))
              (timeout [s2] (exact (VsM.CExt.trans s s1 s2 ka kb1)))
              (noclaim [why s2] (exact (VsM.CExt.trans s s1 s2 ka kb1)))
              (stuck [cls s2] (exact (VsM.CExt.trans s s1 s2 ka kb1)))))))))
        (thrown [va s1] (exact ka))
        (recur [vs s1] (exact ka))
        (timeout [s1] (exact ka))
        (noclaim [why s1] (exact ka))
        (stuck [cls s1] (exact ka))))

    (theorem VsM.num2_cmp_ckeeps [want (=> VsM.Ord Bool), why (List Nat), va VsM.V, vb VsM.V, s VsM.S,
                                 hva (VsM.IsLong (VsM.S.heap s) va), hvb (VsM.IsLong (VsM.S.heap s) vb)]
      (VsM.CKeeps s (VsM.Res.sink (VsM.num2 (List.cons va (List.cons vb List.nil)) s (VsM.op.cmp want why))))
      (cases hva (intro [i hi]
        (cases hvb (intro [j hj]
          (simp VsM.num2 VsM.args2)
          (rw hi) (rw hj)
          (simp VsM.Num.isNum)
          (have hc (exists [b Bool] (Eq (VsM.op.cmp want why (VsM.Num.long i) (VsM.Num.long j) s)
                                        (VsM.Res.ok (VsM.V.vbool b) s)))
            (exact (VsM.cmp_long want why i j s)))
          (cases hc (intro [b hb]
            (rw hb)
            (simp VsM.Res.sink)
            (exact (VsM.CExt.refl s)))))))))

    (theorem VsM.OpTy2.ckeeps [p VsM.Prog, ih VsM.EvalFn, op VsM.Op, ta VsM.Ty, tb VsM.Ty, t VsM.Ty, r VsM.Row,
                              ho (VsM.OpTy2 op ta tb t r), va VsM.V, vb VsM.V, s VsM.S,
                              hva (VsM.ValTy (VsM.S.heap s) va ta), hvb (VsM.ValTy (VsM.S.heap s) vb tb)]
      (VsM.CKeeps s (VsM.Res.sink (VsM.prim p ih op (List.cons va (List.cons vb List.nil)) (VsM.S.tick s op))))
      (cases s
        (mk [H c tr]
          (cases c
            (mk [ops al ho1 dr fr li pk sc]
              (cases ho
                (lt [r] (exact (VsM.num2_cmp_ckeeps VsM.Ord.isLt "lt" va vb
                                 (VsM.S.tick (VsM.S.mk H (VsM.Cost.mk ops al ho1 dr fr li pk sc) tr) VsM.Op.lt) hva hvb)))
                (le [r] (exact (VsM.num2_cmp_ckeeps VsM.Ord.isLe "le" va vb
                                 (VsM.S.tick (VsM.S.mk H (VsM.Cost.mk ops al ho1 dr fr li pk sc) tr) VsM.Op.le) hva hvb)))
                (gt [r] (exact (VsM.num2_cmp_ckeeps VsM.Ord.isGt "gt" va vb
                                 (VsM.S.tick (VsM.S.mk H (VsM.Cost.mk ops al ho1 dr fr li pk sc) tr) VsM.Op.gt) hva hvb)))
                (ge [r] (exact (VsM.num2_cmp_ckeeps VsM.Ord.isGe "ge" va vb
                                 (VsM.S.tick (VsM.S.mk H (VsM.Cost.mk ops al ho1 dr fr li pk sc) tr) VsM.Op.ge) hva hvb)))
                (numEquals [r] (exact (VsM.num2_cmp_ckeeps VsM.Ord.isEq "num-equals" va vb
                                        (VsM.S.tick (VsM.S.mk H (VsM.Cost.mk ops al ho1 dr fr li pk sc) tr)
                                                    VsM.Op.numEquals) hva hvb)))))))))

    ;; the evaluator keeps the cost's blocks and live count: by induction on the fuel
    (theorem VsM.ckeeps_ev [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, hp (VsM.ProgOk p), n Nat]
      (forall [G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, env (List VsM.V), s VsM.S]
        (=> (VsM.HasType p G e t r) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (VsM.CKeeps s (VsM.ev p g h sc n env e s))))
      (induction n
        (zero (intro G e t r env s ht he hh) (exact (VsM.CExt.refl s)))
        (succ [j ih] (intro G e t r env s ht he hh)
          (cases ht
            (lit [G v t r hv] (exact (VsM.CExt.refl s)))
            (loc [G i t o r hi]
              (simp VsM.ev VsM.step)
              (generalize (VsM.nth env i) ov)
              (cases ov (none (exact (VsM.CExt.refl s))) (some [v] (exact (VsM.CExt.refl s)))))
            (glob [G name v t r hn hv]
              (simp VsM.ev VsM.step)
              (rw hn)
              (exact (VsM.CExt.refl s)))
            (throw1 [G e1 t1 t r h1 hth]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.CKeeps s1 (VsM.Res.thrown v s1))))
                (intro v s1 hv hok hle)
                (exact (VsM.CExt.refl s1)))
              (exact (VsM.CKeeps.bind t1 r s (VsM.ev p g h sc j env e1 s)
                        (fun [v VsM.V, s1 VsM.S] (VsM.Res.thrown v s1))
                        (VsM.sound_ev p g h sc hp j G e1 t1 r env s h1 he hh)
                        (ih G e1 t1 r env s h1 he hh) hk)))
            (evalf [G form r] (exact (VsM.CExt.refl s)))
            (ifNil [G i t0 o a b t r hi ha hb]
              (exact (VsM.ifNil_step p g h sc (fun [t2 VsM.Ty, r2 VsM.Row, s2 VsM.S, res VsM.Res] (VsM.CKeeps s2 res))
                        (fun [t2 VsM.Ty, r2 VsM.Row, s2 VsM.S] (VsM.CExt.refl s2)) j G i t0 o a b t r env s ih hi ha hb he hh)))
            (let1 [G e1 body t1 o1 t r h1 h2]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v t1) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.CKeeps s1 (VsM.ev p g h sc j (List.cons v env) body s1))))
                (intro v s1 hv hok hle)
                (exact (ih (List.cons (Prod.mk t1 o1) G) body t r (List.cons v env) s1 h2
                           (And.intro hv (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he)) hok)))
              (exact (VsM.CKeeps.bind t1 r s (VsM.ev p g h sc j env e1 s)
                        (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc j (List.cons v env) body s1))
                        (VsM.sound_ev p g h sc hp j G e1 t1 r env s h1 he hh)
                        (ih G e1 t1 r env s h1 he hh) hk)))
            (if1 [G c a b tc t r hc ha hb]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v tc) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.CKeeps s1 (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))))
                (intro v s1 hv hok hle)
                (generalize (VsM.truthy v) tv)
                (cases tv
                  (false (exact (ih G b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
                  (true (exact (ih G a t r env s1 ha (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))))
              (exact (VsM.CKeeps.bind tc r s (VsM.ev p g h sc j env c s)
                        (fun [v VsM.V, s1 VsM.S]
                          (if (VsM.truthy v) (VsM.ev p g h sc j env a s1) (VsM.ev p g h sc j env b s1)))
                        (VsM.sound_ev p g h sc hp j G c tc r env s hc he hh)
                        (ih G c tc r env s hc he hh) hk)))
            (seq2 [G a b ta t r ha hb]
              (have hk (forall [v VsM.V, s1 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s1) v ta) (VsM.HeapOk (VsM.S.heap s1))
                             (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
                             (VsM.CKeeps s1 (VsM.ev p g h sc j env b s1))))
                (intro v s1 hv hok hle)
                (exact (ih G b t r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (exact (VsM.CKeeps.bind ta r s (VsM.ev p g h sc j env a s)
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
                              (VsM.CKeeps s1 (VsM.ev p g h sc j env b s1))))
                (intro s1 hok hle)
                (exact (ih G b tb r env s1 hb (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hle env G he) hok)))
              (have hk (forall [va VsM.V, vb VsM.V, s2 VsM.S]
                         (=> (VsM.ValTy (VsM.S.heap s2) va ta) (VsM.ValTy (VsM.S.heap s2) vb tb)
                             (VsM.HeapOk (VsM.S.heap s2)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2))
                             (VsM.CKeeps s2 (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op (List.cons va (List.cons vb List.nil))
                                                     (VsM.S.tick s2 op))))))
                (intro va vb s2 hva hvb hok hle)
                (exact (VsM.OpTy2.ckeeps p (VsM.ev p g h sc j) op ta tb t r ho va vb s2 hva hvb)))
              (exact (VsM.CKeeps.args2 (VsM.ev p g h sc j) env a b s ta tb r
                        (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc j) op vs (VsM.S.tick s1 op))))
                        (VsM.sound_ev p g h sc hp j G a ta r env s ha he hh)
                        (ih G a ta r env s ha he hh) hb2 kb2 hk)))
            (loop1 [G inits body ts t r hi hb hs ht hth]
              (have hw (VsM.Walk p g h sc j) (exact (VsM.sound_walk p g h sc j)))
              (cases hw (intro [wa w1] (cases w1 (intro [wsa w2] (cases w2 (intro [wb w3] (cases w3 (intro [wsb wc]
                (have hq (forall [G2 VsM.Ctx, e2 VsM.E, t2 VsM.Ty, r2 VsM.Row, env2 (List VsM.V), s2 VsM.S]
                           (=> (VsM.HasType p G2 e2 t2 r2) (Eq (VsM.anyE e2) true) (VsM.EnvTy (VsM.S.heap s2) env2 G2)
                               (VsM.HeapOk (VsM.S.heap s2)) (VsM.CExt s2 (VsM.Res.state (VsM.ev p g h sc j env2 e2 s2)))))
                  (intro G2 e2 t2 r2 env2 s2 ht2 hf2 he2 hh2) (exact (ih G2 e2 t2 r2 env2 s2 ht2 he2 hh2)))
                (have hrel (VsM.CExt s (VsM.ResL.state (VsM.evArgs (VsM.ev p g h sc j) env inits s)))
                  (exact (VsM.args_rel p g h sc j VsM.CExt VsM.anyE VsM.CExt.refl VsM.CExt.trans wa hq inits
                                       G ts r env s hi (VsM.allE_any inits) he hh)))
                (have hargs (VsM.PostL ts r (VsM.S.heap s) (VsM.evArgs (VsM.ev p g h sc j) env inits s))
                  (exact (VsM.args_post p g h sc j wa inits G ts r env s hi he hh)))
                (change (VsM.CKeeps s (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc j) env inits s)
                                                (fun [vs (List VsM.V), s1 VsM.S] (VsM.evLoop (VsM.ev p g h sc j) env body vs s1)))))
                (revert hrel) (generalize (VsM.evArgs (VsM.ev p g h sc j) env inits s) q) (intro hrel hargs)
                (cases q
                  (ok [vs s1]
                    (cases hargs (intro [hvs hr] (cases hr (intro [hok hl]
                      (have hc (And (VsM.Post t r (VsM.S.heap s1) (VsM.evLoop (VsM.ev p g h sc j) env body vs s1))
                                    (VsM.KeepOut s1 (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs s1))))
                        (exact (wc G ts body t r env vs s1 hb hs ht hth
                                   (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hl env G he) hvs hok)))
                      (cases hc (intro [hc1 hc2]
                        (exact (VsM.CExt.trans s s1 (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs s1)) hrel
                                 (VsM.KeepOut.cext s1 (VsM.Res.state (VsM.evLoop (VsM.ev p g h sc j) env body vs s1)) hc2))))))))))
                  (stop [res] (exact hrel))))))))))))))))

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
      (have hp0 (Eq (VsM.allPlain (the (List VsM.Ev) List.nil)) true) (rfl))
      (cases res
        (ok [v s1]
          (cases s1 (mk [H1 c1 tr1]
            (cases hk (intro [hn hr]
              (cases hr (intro [hti hpl]
                (injection heq ho) (subst ho)
                (constructor)
                (next (exact (hti hi)))
                (next (constructor)
                      (next (exact (VsM.plain_nfwh (VsM.rev tr1) (VsM.allPlain_rev tr1 (hpl hp0)))))
                      (next (intro l c hc hl hn0)
                            (have hx (Eq (the (Option VsM.Cell) Option.none) (Option.some c))
                              (rw (<- (hn l hn0))) (exact hc))
                            (discriminate hx))))))))))
        (thrown [v s1]
          (cases s1 (mk [H1 c1 tr1]
            (cases hk (intro [hn hr]
              (cases hr (intro [hti hpl]
                (injection heq ho) (subst ho)
                (constructor)
                (next (exact (hti hi)))
                (next (constructor)
                      (next (exact (VsM.plain_nfwh (VsM.rev tr1) (VsM.allPlain_rev tr1 (hpl hp0)))))
                      (next (intro l c hc hl hn0)
                            (have hx (Eq (the (Option VsM.Cell) Option.none) (Option.some c))
                              (rw (<- (hn l hn0))) (exact hc))
                            (discriminate hx))))))))))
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
      (have hp0 (Eq (VsM.allPlain (the (List VsM.Ev) List.nil)) true) (rfl))
      (have hw (forall [s1 VsM.S] (=> (VsM.Ext (VsM.S.mk H VsM.Cost.zero List.nil) s1)
                                      (Eq (VsM.traceWithin g (VsM.rev (VsM.S.trace s1))) true)))
        (intro s1 hx)
        (cases hx (intro [hn hr] (cases hr (intro [hti hpl]
          (exact (VsM.plain_within g (VsM.rev (VsM.S.trace s1)) (VsM.allPlain_rev (VsM.S.trace s1) (hpl hp0)))))))))
      (cases res
        (ok [v s1] (exact (hw s1 hk)))
        (thrown [v s1] (exact (hw s1 hk)))
        (recur [vs s1] (exact (hw s1 hk)))
        (timeout [s1] (exact (hw s1 hk)))
        (noclaim [why s1] (exact (hw s1 hk)))
        (stuck [cls s1] (exact (hw s1 hk)))))

    ;; ── group 3: fuel, then the never-build rule ─────────────────────────────────────────────────────────────────────────
    ;; fuel: an evaluation that finished answers the same with more fuel
    (def VsM.Res.fin [r VsM.Res] Bool (match r ((timeout s) false) (_ true)))
    (def VsM.ResL.fin [r VsM.ResL] Bool (match r ((ok vs s) true) ((stop r1) (VsM.Res.fin r1))))
    ;; ih2 extends ih: wherever ih finishes, ih2 answers what it answers
    (def VsM.EvalFn.le [ih VsM.EvalFn, ih2 VsM.EvalFn] Prop
      (forall [env (List VsM.V), e VsM.E, s VsM.S]
        (=> (Eq (VsM.Res.fin (ih env e s)) true) (Eq (ih2 env e s) (ih env e s)))))

    (theorem VsM.Res.bind_mono [r VsM.Res, r2 VsM.Res, k (=> VsM.V VsM.S VsM.Res), k2 (=> VsM.V VsM.S VsM.Res),
                                hr (=> (Eq (VsM.Res.fin r) true) (Eq r2 r)),
                                hk (forall [v VsM.V, s1 VsM.S]
                                     (=> (Eq (VsM.Res.fin (k v s1)) true) (Eq (k2 v s1) (k v s1)))),
                                hf (Eq (VsM.Res.fin (VsM.Res.bind r k)) true)]
      (Eq (VsM.Res.bind r2 k2) (VsM.Res.bind r k))
      (cases r
        (ok [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.ok v s1)) true) (rfl)) (rw (hr hx)) (exact (hk v s1 hf)))
        (thrown [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.thrown v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (recur [vs s1] (have hx (Eq (VsM.Res.fin (VsM.Res.recur vs s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (timeout [s1] (discriminate hf))
        (noclaim [why s1] (have hx (Eq (VsM.Res.fin (VsM.Res.noclaim why s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (stuck [cls s1] (have hx (Eq (VsM.Res.fin (VsM.Res.stuck cls s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))))

    (theorem VsM.ResL.bind_mono [r VsM.ResL, r2 VsM.ResL, k (=> (List VsM.V) VsM.S VsM.Res),
                                 k2 (=> (List VsM.V) VsM.S VsM.Res),
                                 hr (=> (Eq (VsM.ResL.fin r) true) (Eq r2 r)),
                                 hk (forall [vs (List VsM.V), s1 VsM.S]
                                      (=> (Eq (VsM.Res.fin (k vs s1)) true) (Eq (k2 vs s1) (k vs s1)))),
                                 hf (Eq (VsM.Res.fin (VsM.ResL.bind r k)) true)]
      (Eq (VsM.ResL.bind r2 k2) (VsM.ResL.bind r k))
      (cases r
        (ok [vs s1] (have hx (Eq (VsM.ResL.fin (VsM.ResL.ok vs s1)) true) (rfl)) (rw (hr hx)) (exact (hk vs s1 hf)))
        (stop [r1] (have hx (Eq (VsM.ResL.fin (VsM.ResL.stop r1)) true) (exact hf)) (rw (hr hx)) (try (rfl)))))

    (theorem VsM.Res.close_mono [r VsM.Res, r2 VsM.Res, hr (=> (Eq (VsM.Res.fin r) true) (Eq r2 r)),
                                 hf (Eq (VsM.Res.fin (VsM.Res.close r)) true)]
      (Eq (VsM.Res.close r2) (VsM.Res.close r))
      (cases r
        (ok [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.ok v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (thrown [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.thrown v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (recur [vs s1] (have hx (Eq (VsM.Res.fin (VsM.Res.recur vs s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (timeout [s1] (discriminate hf))
        (noclaim [why s1] (have hx (Eq (VsM.Res.fin (VsM.Res.noclaim why s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (stuck [cls s1] (have hx (Eq (VsM.Res.fin (VsM.Res.stuck cls s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))))

    (theorem VsM.evArgs_mono [ih VsM.EvalFn, ih2 VsM.EvalFn, hle (VsM.EvalFn.le ih ih2), env (List VsM.V), es VsM.Es]
      (forall [s VsM.S]
        (=> (Eq (VsM.ResL.fin (VsM.evArgs ih env es s)) true) (Eq (VsM.evArgs ih2 env es s) (VsM.evArgs ih env es s))))
      (induction es
        (enil (intro s hf) (rfl))
        (econs [e rest ihe ihr]
          (intro s hf)
          (have hf2 (Eq (VsM.ResL.fin (VsM.argsStep (ih env e s) (fun [s1 VsM.S] (VsM.evArgs ih env rest s1)))) true)
            (exact hf))
          (change (Eq (VsM.argsStep (ih2 env e s) (fun [s1 VsM.S] (VsM.evArgs ih2 env rest s1)))
                      (VsM.argsStep (ih env e s) (fun [s1 VsM.S] (VsM.evArgs ih env rest s1)))))
          (have hr (=> (Eq (VsM.Res.fin (ih env e s)) true) (Eq (ih2 env e s) (ih env e s))) (exact (hle env e s)))
          (clear hf)
          (revert hf2)
          (generalize (ih2 env e s) r2) (generalize (ih env e s) r)
          (intro hf2 hr)
          (cases r
            (ok [v s1]
              (have hx (Eq (VsM.Res.fin (VsM.Res.ok v s1)) true) (rfl)) (rw (hr hx))
              (simp VsM.argsStep) (simp VsM.argsStep :at hf2)
              (have hrest (=> (Eq (VsM.ResL.fin (VsM.evArgs ih env rest s1)) true)
                              (Eq (VsM.evArgs ih2 env rest s1) (VsM.evArgs ih env rest s1)))
                (exact (ihr s1)))
              (revert hf2)
              (generalize (VsM.evArgs ih2 env rest s1) q2) (generalize (VsM.evArgs ih env rest s1) q)
              (intro hf2 hr hx hrest)
              (cases q
                (ok [vs s2] (have hy (Eq (VsM.ResL.fin (VsM.ResL.ok vs s2)) true) (rfl)) (rw (hrest hy)) (try (rfl)))
                (stop [r1] (have hy (Eq (VsM.ResL.fin (VsM.ResL.stop r1)) true) (exact hf2)) (rw (hrest hy)) (try (rfl)))))
            (thrown [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.thrown v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
            (recur [vs s1] (have hx (Eq (VsM.Res.fin (VsM.Res.recur vs s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
            (timeout [s1] (discriminate hf2))
            (noclaim [why s1] (have hx (Eq (VsM.Res.fin (VsM.Res.noclaim why s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
            (stuck [cls s1] (have hx (Eq (VsM.Res.fin (VsM.Res.stuck cls s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))))))

    (theorem VsM.apply_mono [p VsM.Prog, ih VsM.EvalFn, ih2 VsM.EvalFn, hle (VsM.EvalFn.le ih ih2), f VsM.V,
                             args (List VsM.V), s VsM.S, hf (Eq (VsM.Res.fin (VsM.apply p ih f args s)) true)]
      (Eq (VsM.apply p ih2 f args s) (VsM.apply p ih f args s))
      (cases f
        (vref [l]
          (simp VsM.apply :at hf) (simp VsM.apply)
          (revert hf) (generalize (VsM.blkAt (VsM.S.heap s) l) ob) (intro hf)
          (cases ob
            (none (rfl))
            (some [b]
              (cases b
                (bfn [code caps]
                  (simp :at hf) (simp)
                  (revert hf) (generalize (VsM.codeAt (VsM.Prog.code p) code) oc) (intro hf)
                  (cases oc
                    (none (rfl))
                    (some [body]
                      (simp :at hf) (simp)
                      (exact (VsM.Res.close_mono (ih (VsM.revAppend args caps) body (VsM.pushScope s))
                                                 (ih2 (VsM.revAppend args caps) body (VsM.pushScope s))
                                                 (hle (VsM.revAppend args caps) body (VsM.pushScope s)) hf))))))
              (all (rfl))))))
      (all (rfl)))

    (theorem VsM.prim_mono [p VsM.Prog, ih VsM.EvalFn, ih2 VsM.EvalFn, hle (VsM.EvalFn.le ih ih2), op VsM.Op,
                            vs (List VsM.V), s VsM.S, hf (Eq (VsM.Res.fin (VsM.prim p ih op vs s)) true)]
      (Eq (VsM.prim p ih2 op vs s) (VsM.prim p ih op vs s))
      (cases op
        (swap
          (simp VsM.prim :at hf) (simp VsM.prim)
          (cases vs
            (nil (rfl))
            (cons [a t]
              (cases t
                (nil (rfl))
                (cons [f more]
                  (simp :at hf) (simp)
                  (revert hf) (generalize (VsM.cellOf (VsM.S.heap s) a) oq) (intro hf)
                  (cases oq
                    (none (rfl))
                    (some [q]
                      (cases q (mk [l kv]
                        (cases kv (mk [kind old]
                          (simp :at hf) (simp)
                          (have hr (=> (Eq (VsM.Res.fin (VsM.apply p ih f (List.cons old more) s)) true)
                                       (Eq (VsM.apply p ih2 f (List.cons old more) s) (VsM.apply p ih f (List.cons old more) s)))
                            (intro hx) (exact (VsM.apply_mono p ih ih2 hle f (List.cons old more) s hx)))
                          (have hk (forall [v VsM.V, s1 VsM.S]
                                     (=> (Eq (VsM.Res.fin (VsM.op.reset a v s1)) true)
                                         (Eq (VsM.op.reset a v s1) (VsM.op.reset a v s1))))
                            (intro v s1 hy) (rfl))
                          (exact (VsM.Res.bind_mono (VsM.apply p ih f (List.cons old more) s)
                                                    (VsM.apply p ih2 f (List.cons old more) s)
                                                    (fun [v VsM.V, s1 VsM.S] (VsM.op.reset a v s1))
                                                    (fun [v VsM.V, s1 VsM.S] (VsM.op.reset a v s1))
                                                    hr hk hf)))))))))))))
        (apply
          (simp VsM.prim :at hf) (simp VsM.prim)
          (cases vs
            (nil (rfl))
            (cons [f t]
              (cases t
                (nil (rfl))
                (cons [xs more]
                  (cases more
                    (cons [y z] (rfl))
                    (nil
                      (simp :at hf) (simp)
                      (cases xs
                        (vnil (exact (VsM.apply_mono p ih ih2 hle f List.nil s hf)))
                        (vref [l]
                          (simp :at hf) (simp)
                          (revert hf) (generalize (VsM.blkAt (VsM.S.heap s) l) ob) (intro hf)
                          (cases ob
                            (none (rfl))
                            (some [b]
                              (simp :at hf) (simp)
                              (revert hf) (generalize (VsM.seqItems b) oi) (intro hf)
                              (cases oi
                                (none (rfl))
                                (some [items] (exact (VsM.apply_mono p ih ih2 hle f items s hf))))))))
                      (all (rfl))))))))))
      (all (rfl)))

    (theorem VsM.evLoop_mono [ih VsM.EvalFn, ih2 VsM.EvalFn, hle (VsM.EvalFn.le ih ih2), env (List VsM.V), body VsM.E,
                              vs (List VsM.V), s VsM.S, hf (Eq (VsM.Res.fin (VsM.evLoop ih env body vs s)) true)]
      (Eq (VsM.evLoop ih2 env body vs s) (VsM.evLoop ih env body vs s))
      (simp VsM.evLoop :at hf) (simp VsM.evLoop)
      (have hr (=> (Eq (VsM.Res.fin (ih (VsM.revAppend vs env) body (VsM.pushScope s))) true)
                   (Eq (ih2 (VsM.revAppend vs env) body (VsM.pushScope s)) (ih (VsM.revAppend vs env) body (VsM.pushScope s))))
        (exact (hle (VsM.revAppend vs env) body (VsM.pushScope s))))
      (revert hf)
      (generalize (ih2 (VsM.revAppend vs env) body (VsM.pushScope s)) r2)
      (generalize (ih (VsM.revAppend vs env) body (VsM.pushScope s)) r)
      (intro hf hr)
      (cases r
        (ok [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.ok v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (thrown [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.thrown v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (recur [vs1 s1] (have hx (Eq (VsM.Res.fin (VsM.Res.recur vs1 s1)) true) (rfl)) (rw (hr hx))
                        (exact (hle env (VsM.E.loop1 (VsM.lits vs1) body) (VsM.closeScopeL s1 vs1) hf)))
        (timeout [s1] (discriminate hf))
        (noclaim [why s1] (have hx (Eq (VsM.Res.fin (VsM.Res.noclaim why s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (stuck [cls s1] (have hx (Eq (VsM.Res.fin (VsM.Res.stuck cls s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))))

    (theorem VsM.evTry_mono [ih VsM.EvalFn, ih2 VsM.EvalFn, hle (VsM.EvalFn.le ih ih2), env (List VsM.V), body VsM.E,
                             handler VsM.E, s VsM.S, hf (Eq (VsM.Res.fin (VsM.evTry ih env body handler s)) true)]
      (Eq (VsM.evTry ih2 env body handler s) (VsM.evTry ih env body handler s))
      (simp VsM.evTry :at hf) (simp VsM.evTry)
      (have hr (=> (Eq (VsM.Res.fin (ih env body s)) true) (Eq (ih2 env body s) (ih env body s))) (exact (hle env body s)))
      (revert hf)
      (generalize (ih2 env body s) r2) (generalize (ih env body s) r)
      (intro hf hr)
      (cases r
        (ok [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.ok v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (thrown [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.thrown v s1)) true) (rfl)) (rw (hr hx))
                       (exact (hle (List.cons v env) handler s1 hf)))
        (recur [vs1 s1] (have hx (Eq (VsM.Res.fin (VsM.Res.recur vs1 s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (timeout [s1] (discriminate hf))
        (noclaim [why s1] (have hx (Eq (VsM.Res.fin (VsM.Res.noclaim why s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
        (stuck [cls s1] (have hx (Eq (VsM.Res.fin (VsM.Res.stuck cls s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))))

    ;; the sink box leaves a reference as it is, and keeps a result finished: it changes only an ok's value and state
    (theorem VsM.Res.sink_ref [l Nat, s VsM.S]
      (Eq (VsM.Res.sink (VsM.Res.ok (VsM.V.vref l) s)) (VsM.Res.ok (VsM.V.vref l) s))
      (rfl))
    (theorem VsM.Res.sink_fin [r VsM.Res, h (Eq (VsM.Res.fin (VsM.Res.sink r)) true)] (Eq (VsM.Res.fin r) true)
      (cases r
        (ok [v s] (rfl))
        (thrown [v s] (exact h))
        (recur [vs s] (exact h))
        (timeout [s] (exact h))
        (noclaim [why s] (exact h))
        (stuck [cls s] (exact h))))

    (theorem VsM.step_mono [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, ih VsM.EvalFn, ih2 VsM.EvalFn,
                            hle (VsM.EvalFn.le ih ih2), env (List VsM.V), e VsM.E, s VsM.S,
                            hf (Eq (VsM.Res.fin (VsM.step p g h sc ih env e s)) true)]
      (Eq (VsM.step p g h sc ih2 env e s) (VsM.step p g h sc ih env e s))
      (cases e
        (let1 [e1 body]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (ih (List.cons v env) body s1)) true)
                         (Eq (ih2 (List.cons v env) body s1) (ih (List.cons v env) body s1))))
            (intro v s1 hx) (exact (hle (List.cons v env) body s1 hx)))
          (exact (VsM.Res.bind_mono (ih env e1 s) (ih2 env e1 s)
                    (fun [v VsM.V, s1 VsM.S] (ih (List.cons v env) body s1))
                    (fun [v VsM.V, s1 VsM.S] (ih2 (List.cons v env) body s1))
                    (hle env e1 s) hk hf)))
        (if1 [c a b]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (if (VsM.truthy v) (ih env a s1) (ih env b s1))) true)
                         (Eq (if (VsM.truthy v) (ih2 env a s1) (ih2 env b s1)) (if (VsM.truthy v) (ih env a s1) (ih env b s1)))))
            (intro v s1 hx) (revert hx) (generalize (VsM.truthy v) tv) (intro hx)
            (cases tv (false (exact (hle env b s1 hx))) (true (exact (hle env a s1 hx)))))
          (exact (VsM.Res.bind_mono (ih env c s) (ih2 env c s)
                    (fun [v VsM.V, s1 VsM.S] (if (VsM.truthy v) (ih env a s1) (ih env b s1)))
                    (fun [v VsM.V, s1 VsM.S] (if (VsM.truthy v) (ih2 env a s1) (ih2 env b s1)))
                    (hle env c s) hk hf)))
        (seq2 [a b]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (ih env b s1)) true) (Eq (ih2 env b s1) (ih env b s1))))
            (intro v s1 hx) (exact (hle env b s1 hx)))
          (exact (VsM.Res.bind_mono (ih env a s) (ih2 env a s)
                    (fun [v VsM.V, s1 VsM.S] (ih env b s1)) (fun [v VsM.V, s1 VsM.S] (ih2 env b s1))
                    (hle env a s) hk hf)))
        (app [f args]
          (have hk (forall [fv VsM.V, s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (VsM.ResL.bind (VsM.evArgs ih env args s1)
                                                         (fun [vs (List VsM.V), s2 VsM.S] (VsM.apply p ih fv vs s2)))) true)
                         (Eq (VsM.ResL.bind (VsM.evArgs ih2 env args s1)
                                            (fun [vs (List VsM.V), s2 VsM.S] (VsM.apply p ih2 fv vs s2)))
                             (VsM.ResL.bind (VsM.evArgs ih env args s1)
                                            (fun [vs (List VsM.V), s2 VsM.S] (VsM.apply p ih fv vs s2))))))
            (intro fv s1 hx)
            (have hk2 (forall [vs (List VsM.V), s2 VsM.S]
                        (=> (Eq (VsM.Res.fin (VsM.apply p ih fv vs s2)) true)
                            (Eq (VsM.apply p ih2 fv vs s2) (VsM.apply p ih fv vs s2))))
              (intro vs s2 hy) (exact (VsM.apply_mono p ih ih2 hle fv vs s2 hy)))
            (exact (VsM.ResL.bind_mono (VsM.evArgs ih env args s1) (VsM.evArgs ih2 env args s1)
                      (fun [vs (List VsM.V), s2 VsM.S] (VsM.apply p ih fv vs s2))
                      (fun [vs (List VsM.V), s2 VsM.S] (VsM.apply p ih2 fv vs s2))
                      (VsM.evArgs_mono ih ih2 hle env args s1) hk2 hx)))
          (exact (VsM.Res.bind_mono (ih env f s) (ih2 env f s)
                    (fun [fv VsM.V, s1 VsM.S]
                      (VsM.ResL.bind (VsM.evArgs ih env args s1) (fun [vs (List VsM.V), s2 VsM.S] (VsM.apply p ih fv vs s2))))
                    (fun [fv VsM.V, s1 VsM.S]
                      (VsM.ResL.bind (VsM.evArgs ih2 env args s1) (fun [vs (List VsM.V), s2 VsM.S] (VsM.apply p ih2 fv vs s2))))
                    (hle env f s) hk hf)))
        (prim [op args]
          (have hk (forall [vs (List VsM.V), s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (VsM.Res.sink (VsM.prim p ih op vs (VsM.S.tick s1 op)))) true)
                         (Eq (VsM.Res.sink (VsM.prim p ih2 op vs (VsM.S.tick s1 op)))
                             (VsM.Res.sink (VsM.prim p ih op vs (VsM.S.tick s1 op))))))
            (intro vs s1 hx)
            (have hy (Eq (VsM.Res.fin (VsM.prim p ih op vs (VsM.S.tick s1 op))) true)
              (exact (VsM.Res.sink_fin (VsM.prim p ih op vs (VsM.S.tick s1 op)) hx)))
            (rw (VsM.prim_mono p ih ih2 hle op vs (VsM.S.tick s1 op) hy)) (try (rfl)))
          (exact (VsM.ResL.bind_mono (VsM.evArgs ih env args s) (VsM.evArgs ih2 env args s)
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.sink (VsM.prim p ih op vs (VsM.S.tick s1 op))))
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.sink (VsM.prim p ih2 op vs (VsM.S.tick s1 op))))
                    (VsM.evArgs_mono ih ih2 hle env args s) hk hf)))
        (primRaw [op args]
          (have hk (forall [vs (List VsM.V), s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (VsM.prim p ih op vs (VsM.S.tick s1 op))) true)
                         (Eq (VsM.prim p ih2 op vs (VsM.S.tick s1 op)) (VsM.prim p ih op vs (VsM.S.tick s1 op)))))
            (intro vs s1 hx) (exact (VsM.prim_mono p ih ih2 hle op vs (VsM.S.tick s1 op) hx)))
          (exact (VsM.ResL.bind_mono (VsM.evArgs ih env args s) (VsM.evArgs ih2 env args s)
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.prim p ih op vs (VsM.S.tick s1 op)))
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.prim p ih2 op vs (VsM.S.tick s1 op)))
                    (VsM.evArgs_mono ih ih2 hle env args s) hk hf)))
        (loop1 [inits body]
          (have hk (forall [vs (List VsM.V), s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (VsM.evLoop ih env body vs s1)) true)
                         (Eq (VsM.evLoop ih2 env body vs s1) (VsM.evLoop ih env body vs s1))))
            (intro vs s1 hx) (exact (VsM.evLoop_mono ih ih2 hle env body vs s1 hx)))
          (exact (VsM.ResL.bind_mono (VsM.evArgs ih env inits s) (VsM.evArgs ih2 env inits s)
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.evLoop ih env body vs s1))
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.evLoop ih2 env body vs s1))
                    (VsM.evArgs_mono ih ih2 hle env inits s) hk hf)))
        (recur1 [args]
          (have hk (forall [vs (List VsM.V), s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (VsM.Res.recur vs s1)) true) (Eq (VsM.Res.recur vs s1) (VsM.Res.recur vs s1))))
            (intro vs s1 hx) (rfl))
          (exact (VsM.ResL.bind_mono (VsM.evArgs ih env args s) (VsM.evArgs ih2 env args s)
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.recur vs s1))
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.recur vs s1))
                    (VsM.evArgs_mono ih ih2 hle env args s) hk hf)))
        (throw1 [e1]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (VsM.Res.thrown v s1)) true) (Eq (VsM.Res.thrown v s1) (VsM.Res.thrown v s1))))
            (intro v s1 hx) (rfl))
          (exact (VsM.Res.bind_mono (ih env e1 s) (ih2 env e1 s)
                    (fun [v VsM.V, s1 VsM.S] (VsM.Res.thrown v s1)) (fun [v VsM.V, s1 VsM.S] (VsM.Res.thrown v s1))
                    (hle env e1 s) hk hf)))
        (try1 [body handler] (exact (VsM.evTry_mono ih ih2 hle env body handler s hf)))
        (host [cap op args]
          (have hk (forall [vs (List VsM.V), s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (VsM.evHost h cap op vs s1)) true)
                         (Eq (VsM.evHost h cap op vs s1) (VsM.evHost h cap op vs s1))))
            (intro vs s1 hx) (rfl))
          (exact (VsM.ResL.bind_mono (VsM.evArgs ih env args s) (VsM.evArgs ih2 env args s)
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.evHost h cap op vs s1))
                    (fun [vs (List VsM.V), s1 VsM.S] (VsM.evHost h cap op vs s1))
                    (VsM.evArgs_mono ih ih2 hle env args s) hk hf)))
        (cast [t e1]
          (have hk (forall [v VsM.V, s1 VsM.S]
                     (=> (Eq (VsM.Res.fin (VsM.evCast t v s1)) true) (Eq (VsM.evCast t v s1) (VsM.evCast t v s1))))
            (intro v s1 hx) (rfl))
          (exact (VsM.Res.bind_mono (ih env e1 s) (ih2 env e1 s)
                    (fun [v VsM.V, s1 VsM.S] (VsM.evCast t v s1)) (fun [v VsM.V, s1 VsM.S] (VsM.evCast t v s1))
                    (hle env e1 s) hk hf))))
      (all (rfl)))

    ;; the evaluator at fuel n+1 extends the evaluator at fuel n
    (theorem VsM.ev_mono [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat]
      (VsM.EvalFn.le (VsM.ev p g h sc n) (VsM.ev p g h sc (Nat.succ n)))
      (induction n
        (zero (intro env e s hf) (discriminate hf))
        (succ [j ih] (intro env e s hf)
          (exact (VsM.step_mono p g h sc (VsM.ev p g h sc j) (VsM.ev p g h sc (Nat.succ j)) ih env e s hf)))))

    (theorem VsM.EvalFn.le.trans [a VsM.EvalFn, b VsM.EvalFn, c VsM.EvalFn, hab (VsM.EvalFn.le a b), hbc (VsM.EvalFn.le b c)]
      (VsM.EvalFn.le a c)
      (intro env e s hf)
      (have h1 (Eq (b env e s) (a env e s)) (exact (hab env e s hf)))
      (have h2 (Eq (VsM.Res.fin (b env e s)) true) (rw h1) (exact hf))
      (rw (hbc env e s h2)) (exact h1))

    ;; more fuel answers what less fuel finished with
    (theorem VsM.ev_mono_add [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, j Nat, d Nat]
      (VsM.EvalFn.le (VsM.ev p g h sc j) (VsM.ev p g h sc (Nat.add j d)))
      (induction d
        (zero (intro env e s hf) (rfl))
        (succ [d1 ih]
          (exact (VsM.EvalFn.le.trans (VsM.ev p g h sc j) (VsM.ev p g h sc (Nat.add j d1))
                                      (VsM.ev p g h sc (Nat.add j (Nat.succ d1)))
                                      ih (VsM.ev_mono p g h sc (Nat.add j d1)))))))

    ;; group 3, the never-build rule: (count (vector a …)) is equivalent to its arguments in order, then their count

    ;; ── small facts ────────────────────────────────────────────────────────────────────────────────────────────────────
    (def VsM.pS [q (Prod VsM.V VsM.S)] VsM.S (match q ((mk v s) s)))
    (def VsM.qS [q (Prod (List VsM.V) VsM.S)] VsM.S (match q ((mk vs s) s)))
    (def VsM.qV [q (Prod (List VsM.V) VsM.S)] (List VsM.V) (match q ((mk vs s) vs)))
    (def VsM.aS [q (Prod Nat VsM.S)] VsM.S (match q ((mk l s) s)))
    (def VsM.aL [q (Prod Nat VsM.S)] Nat (match q ((mk l s) l)))
    (def VsM.Res.okB [r VsM.Res] Bool (match r ((ok v s) true) (_ false)))
    (def VsM.Res.sane [r VsM.Res] Bool (match r ((recur vs s) false) ((stuck cls s) false) (_ true)))
    (def VsM.ResL.sane [r VsM.ResL] Bool (match r ((ok vs s) true) ((stop r1) (VsM.Res.sane r1))))
    ;; s2 made no host call that s had not made: what it added to the trace is not a host event
    (def VsM.Quiet [s VsM.S, s2 VsM.S] Prop (Eq (VsM.hostEvs (VsM.S.trace s2)) (VsM.hostEvs (VsM.S.trace s))))

    (theorem VsM.EvalFn.le.refl [ih VsM.EvalFn] (VsM.EvalFn.le ih ih)
      (intro env e s hf) (rfl))

    (theorem VsM.heap_tick [s VsM.S, o VsM.Op] (Eq (VsM.S.heap (VsM.S.tick s o)) (VsM.S.heap s))
      (cases s (mk [H c tr] (rfl))))

    (theorem VsM.obs_long [H VsM.Heap, i Int] (Eq (VsM.observe H (VsM.V.vlong i)) (Option.some (VsM.D.dlong i)))
      (rfl))

    (theorem VsM.Res.done_fin [r VsM.Res, o VsM.Out, h (Eq (VsM.Res.toAns r) (VsM.Ans.done o))] (Eq (VsM.Res.fin r) true)
      (cases r (timeout [s] (discriminate h)))
      (all (rfl)))

    (theorem VsM.Res.stuck_fin [r VsM.Res, c (List Nat), tr (List VsM.Ev), h (Eq (VsM.Res.toAns r) (VsM.Ans.stuck c tr))]
      (Eq (VsM.Res.fin r) true)
      (cases r (timeout [s] (discriminate h)))
      (all (rfl)))

    ;; a fresh block is at its location
    (theorem VsM.alloc_at [s VsM.S, b VsM.B]
      (Eq (VsM.blkAt (VsM.S.heap (VsM.aS (VsM.alloc s b))) (VsM.aL (VsM.alloc s b))) (Option.some b))
      (cases s (mk [H c tr]
        (cases H (mk [cells next epoch scopes]
          (simp VsM.alloc VsM.aS VsM.aL VsM.S.heap VsM.blkAt VsM.Heap.cell VsM.Heap.cells VsM.cellAt)
          (rw (VsM.beq_refl next)) (try (rfl)))))))

    ;; ── the trace: allocation, holds and ticks add no host event ──────────────────────────────────────────────────────
    (theorem VsM.Quiet.refl [s VsM.S] (VsM.Quiet s s) (rfl))

    (theorem VsM.Quiet.trans [a VsM.S, b VsM.S, c VsM.S, hab (VsM.Quiet a b), hbc (VsM.Quiet b c)] (VsM.Quiet a c)
      (simp VsM.Quiet :at hab) (simp VsM.Quiet :at hbc) (simp VsM.Quiet)
      (rw hbc) (exact hab))

    (theorem VsM.Quiet.tick [s VsM.S, o VsM.Op] (VsM.Quiet s (VsM.S.tick s o))
      (cases s (mk [H c tr] (rfl))))

    (theorem VsM.Quiet.alloc [s VsM.S, b VsM.B] (VsM.Quiet s (VsM.aS (VsM.alloc s b)))
      (cases s (mk [H c tr] (cases H (mk [cells next epoch scopes] (rfl))))))

    (theorem VsM.Quiet.hold [s VsM.S, l Nat] (VsM.Quiet s (VsM.hold s l))
      (cases s (mk [H c tr]
        (simp VsM.Quiet VsM.hold)
        (generalize (VsM.Heap.cell H l) oc)
        (cases oc (none (rfl)) (some [cell] (rfl))))))

    (theorem VsM.Quiet.allocHold [s VsM.S, b VsM.B]
      (VsM.Quiet s (match (VsM.alloc s b) ((mk l s1) (VsM.hold s1 l))))
      (have qa (VsM.Quiet s (VsM.aS (VsM.alloc s b))) (exact (VsM.Quiet.alloc s b)))
      (revert qa) (generalize (VsM.alloc s b) a) (intro qa)
      (cases a (mk [l s1] (exact (VsM.Quiet.trans s s1 (VsM.hold s1 l) qa (VsM.Quiet.hold s1 l))))))

    (theorem VsM.Quiet.slot [s VsM.S, v VsM.V] (VsM.Quiet s (VsM.pS (VsM.slot s v)))
      (cases v
        (vlong [i]
          (simp VsM.slot VsM.pS)
          (generalize (VsM.inBox i) bx)
          (cases bx
            (true (exact (VsM.Quiet.refl s)))
            (false
              (have qa (VsM.Quiet s (VsM.aS (VsM.alloc s (VsM.B.bbox (VsM.V.vlong i)))))
                (exact (VsM.Quiet.alloc s (VsM.B.bbox (VsM.V.vlong i)))))
              (revert qa) (generalize (VsM.alloc s (VsM.B.bbox (VsM.V.vlong i))) a) (intro qa)
              (cases a (mk [l s1] (exact (VsM.Quiet.trans s s1 (VsM.hold s1 l) qa (VsM.Quiet.hold s1 l))))))))
        (vdouble [bits]
          (simp VsM.slot VsM.pS)
          (have qa (VsM.Quiet s (VsM.aS (VsM.alloc s (VsM.B.bbox (VsM.V.vdouble bits)))))
            (exact (VsM.Quiet.alloc s (VsM.B.bbox (VsM.V.vdouble bits)))))
          (revert qa) (generalize (VsM.alloc s (VsM.B.bbox (VsM.V.vdouble bits))) a) (intro qa)
          (cases a (mk [l s1] (exact (VsM.Quiet.trans s s1 (VsM.hold s1 l) qa (VsM.Quiet.hold s1 l))))))
        (vref [l] (exact (VsM.Quiet.hold s l)))
        ;; vkw and vsym name their field s: named here, so s stays the state
        (vkw [x] (exact (VsM.Quiet.refl s)))
        (vsym [x] (exact (VsM.Quiet.refl s))))
      (all (exact (VsM.Quiet.refl s))))

    ;; slots' cons arm, its recursion folded
    (def VsM.slotsStep [q (Prod VsM.V VsM.S), k (=> VsM.S (Prod (List VsM.V) VsM.S))] (Prod (List VsM.V) VsM.S)
      (match q ((mk v1 s1) (match (k s1) ((mk vs1 s2) (Prod.mk (List.cons v1 vs1) s2))))))

    (theorem VsM.Quiet.slots [vs (List VsM.V)] (forall [s VsM.S] (VsM.Quiet s (VsM.qS (VsM.slots vs s))))
      (induction vs
        (nil (intro s) (exact (VsM.Quiet.refl s)))
        (cons [v t ih] (intro s)
          (change (VsM.Quiet s (VsM.qS (VsM.slotsStep (VsM.slot s v) (fun [s1 VsM.S] (VsM.slots t s1))))))
          (have q1 (VsM.Quiet s (VsM.pS (VsM.slot s v))) (exact (VsM.Quiet.slot s v)))
          (revert q1) (generalize (VsM.slot s v) a) (intro q1)
          (cases a (mk [v1 s1]
            (simp VsM.slotsStep)
            (have q2 (VsM.Quiet s1 (VsM.qS (VsM.slots t s1))) (exact (ih s1)))
            (revert q2) (generalize (VsM.slots t s1) b) (intro q2)
            (cases b (mk [vs1 s2] (exact (VsM.Quiet.trans s s1 s2 q1 q2)))))))))

    (theorem VsM.len_slots [vs (List VsM.V)] (forall [s VsM.S] (Eq (VsM.len (VsM.qV (VsM.slots vs s))) (VsM.len vs)))
      (induction vs
        (nil (intro s) (rfl))
        (cons [v t ih] (intro s)
          (change (Eq (VsM.len (VsM.qV (VsM.slotsStep (VsM.slot s v) (fun [s1 VsM.S] (VsM.slots t s1))))) (Nat.succ (VsM.len t))))
          (generalize (VsM.slot s v) a)
          (cases a (mk [v1 s1]
            (simp VsM.slotsStep)
            (have q2 (Eq (VsM.len (VsM.qV (VsM.slots t s1))) (VsM.len t)) (exact (ih s1)))
            (revert q2) (generalize (VsM.slots t s1) b) (intro q2)
            (cases b (mk [vs1 s2]
              (change (Eq (Nat.succ (VsM.len vs1)) (Nat.succ (VsM.len t))))
              (simp VsM.qV :at q2)
              (rw q2))))))))

    (theorem VsM.hostEvs_revAppend [tr (List VsM.Ev)]
      (forall [acc (List VsM.Ev)]
        (Eq (VsM.hostEvs (VsM.revAppend tr acc)) (VsM.revAppend (VsM.hostEvs tr) (VsM.hostEvs acc))))
      (induction tr
        (nil (intro acc) (rfl))
        (cons [x t ih] (intro acc)
          (change (Eq (VsM.hostEvs (VsM.revAppend t (List.cons x acc)))
                      (VsM.revAppend (VsM.hostEvs (List.cons x t)) (VsM.hostEvs acc))))
          (rw (ih (List.cons x acc)))
          (cases x (host [cap op args] (rfl)))
          (all (rfl)))))

    (theorem VsM.Quiet.rev [s VsM.S, s2 VsM.S, hq (VsM.Quiet s s2)]
      (Eq (VsM.hostEvs (VsM.rev (VsM.S.trace s2))) (VsM.hostEvs (VsM.rev (VsM.S.trace s))))
      (simp VsM.Quiet :at hq)
      (change (Eq (VsM.hostEvs (VsM.revAppend (VsM.S.trace s2) (the (List VsM.Ev) List.nil)))
                  (VsM.hostEvs (VsM.revAppend (VsM.S.trace s) (the (List VsM.Ev) List.nil)))))
      (rw (VsM.hostEvs_revAppend (VsM.S.trace s2) (the (List VsM.Ev) List.nil)))
      (rw (VsM.hostEvs_revAppend (VsM.S.trace s) (the (List VsM.Ev) List.nil)))
      (rw hq) (try (rfl)))

    ;; ── the two ops: a vector is built and readable; its count is its length ─────────────────────────────────────────
    (theorem VsM.vector_ok [vs (List VsM.V), s VsM.S]
      (exists [l Nat] (exists [s2 VsM.S] (exists [items (List VsM.V)]
        (And (Eq (VsM.op.vector vs s) (VsM.Res.ok (VsM.V.vref l) s2))
          (And (Eq (VsM.blkAt (VsM.S.heap s2) l) (Option.some (VsM.B.bvec items)))
            (And (Eq (VsM.len items) (VsM.len vs)) (VsM.Quiet s s2)))))))
      (have hq (VsM.Quiet s (VsM.qS (VsM.slots vs s))) (exact (VsM.Quiet.slots vs s)))
      (have hl (Eq (VsM.len (VsM.qV (VsM.slots vs s))) (VsM.len vs)) (exact (VsM.len_slots vs s)))
      (simp VsM.op.vector VsM.retBlock VsM.mkBlock VsM.Res.ofProd)
      (revert hq) (generalize (VsM.slots vs s) q) (intro hq hl)
      (cases q (mk [vs1 s1]
        (simp VsM.qS :at hq) (simp VsM.qV :at hl) (simp)
        (have ha (Eq (VsM.blkAt (VsM.S.heap (VsM.aS (VsM.alloc s1 (VsM.B.bvec vs1)))) (VsM.aL (VsM.alloc s1 (VsM.B.bvec vs1))))
                     (Option.some (VsM.B.bvec vs1)))
          (exact (VsM.alloc_at s1 (VsM.B.bvec vs1))))
        (have hqa (VsM.Quiet s1 (VsM.aS (VsM.alloc s1 (VsM.B.bvec vs1)))) (exact (VsM.Quiet.alloc s1 (VsM.B.bvec vs1))))
        (revert ha) (generalize (VsM.alloc s1 (VsM.B.bvec vs1)) a) (intro ha hqa)
        (cases a (mk [l s2]
          (simp VsM.aS VsM.aL :at ha) (simp VsM.aS :at hqa)
          (exists l) (exists s2) (exists vs1)
          (constructor)
          (next (rfl))
          (next (constructor)
            (next (exact ha))
            (next (constructor)
              (next (exact hl))
              (next (exact (VsM.Quiet.trans s s1 s2 hq hqa))))))))))

    (theorem VsM.count_vec [l Nat, s3 VsM.S, items (List VsM.V),
                            hb (Eq (VsM.blkAt (VsM.S.heap s3) l) (Option.some (VsM.B.bvec items)))]
      (exists [v VsM.V] (exists [s4 VsM.S]
        (And (Eq (VsM.Res.sink (VsM.op.count (VsM.V.vref l) s3)) (VsM.Res.ok v s4))
          (And (Eq (VsM.observe (VsM.S.heap s4) v) (Option.some (VsM.D.dlong (Int.ofNat (VsM.len items)))))
               (VsM.Quiet s3 s4)))))
      (simp VsM.op.count)
      (rw hb)
      (simp VsM.Res.sink VsM.retLong VsM.mkLong VsM.mkBlock VsM.Res.ofProd)
      (generalize (VsM.inBox (Int.ofNat (VsM.len items))) bx)
      (cases bx
        (true
          (exists (VsM.V.vlong (Int.ofNat (VsM.len items)))) (exists s3)
          (constructor) (next (rfl))
          (next (constructor) (next (rfl)) (next (exact (VsM.Quiet.refl s3)))))
        (false
          (have ha (Eq (VsM.blkAt (VsM.S.heap (VsM.aS (VsM.alloc s3 (VsM.B.bbox (VsM.V.vlong (Int.ofNat (VsM.len items)))))))
                                  (VsM.aL (VsM.alloc s3 (VsM.B.bbox (VsM.V.vlong (Int.ofNat (VsM.len items)))))))
                       (Option.some (VsM.B.bbox (VsM.V.vlong (Int.ofNat (VsM.len items))))))
            (exact (VsM.alloc_at s3 (VsM.B.bbox (VsM.V.vlong (Int.ofNat (VsM.len items)))))))
          (have hqa (VsM.Quiet s3 (VsM.aS (VsM.alloc s3 (VsM.B.bbox (VsM.V.vlong (Int.ofNat (VsM.len items)))))))
            (exact (VsM.Quiet.alloc s3 (VsM.B.bbox (VsM.V.vlong (Int.ofNat (VsM.len items)))))))
          (revert ha) (generalize (VsM.alloc s3 (VsM.B.bbox (VsM.V.vlong (Int.ofNat (VsM.len items))))) a) (intro ha hqa)
          (cases a (mk [l2 s4]
            (simp VsM.aS VsM.aL :at ha) (simp VsM.aS :at hqa)
            (exists (VsM.V.vref l2)) (exists s4)
            (constructor) (next (rfl))
            (next (constructor)
              (next (simp VsM.observe VsM.observeN) (rw ha) (try (rfl)))
              (next (exact hqa))))))))

    ;; ── the arguments ───────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.evArgs_stop_notok [ih VsM.EvalFn, env (List VsM.V), es VsM.Es]
      (forall [s VsM.S, r VsM.Res] (=> (Eq (VsM.evArgs ih env es s) (VsM.ResL.stop r)) (Eq (VsM.Res.okB r) false)))
      (induction es
        (enil (intro s r h) (discriminate h))
        (econs [e rest ihe ihr]
          (intro s r h)
          (have h2 (Eq (VsM.argsStep (ih env e s) (fun [s1 VsM.S] (VsM.evArgs ih env rest s1))) (VsM.ResL.stop r)) (exact h))
          (clear h)
          (revert h2) (generalize (ih env e s) x) (intro h2)
          (cases x
            (ok [v s1]
              (simp VsM.argsStep :at h2)
              (revert h2) (generalize (VsM.evArgs ih env rest s1) q :eq hq) (intro h2)
              (cases q
                (ok [vs s2] (discriminate h2))
                (stop [r1] (injection h2 he) (rw (<- he)) (exact (ihr s1 r1 hq)))))
            (thrown [v s1] (injection h2 he) (rw (<- he)) (try (rfl)))
            (recur [vs s1] (injection h2 he) (rw (<- he)) (try (rfl)))
            (timeout [s1] (injection h2 he) (rw (<- he)) (try (rfl)))
            (noclaim [why s1] (injection h2 he) (rw (<- he)) (try (rfl)))
            (stuck [cls s1] (injection h2 he) (rw (<- he)) (try (rfl)))))))

    (theorem VsM.evArgs_ok_len [ih VsM.EvalFn, env (List VsM.V), es VsM.Es]
      (forall [s VsM.S, vs (List VsM.V), s2 VsM.S]
        (=> (Eq (VsM.evArgs ih env es s) (VsM.ResL.ok vs s2)) (Eq (VsM.len vs) (VsM.lenEs es))))
      (induction es
        (enil (intro s vs s2 h) (injection h hv hs) (rw (<- hv)) (try (rfl)))
        (econs [e rest ihe ihr]
          (intro s vs s2 h)
          (have h2 (Eq (VsM.argsStep (ih env e s) (fun [s1 VsM.S] (VsM.evArgs ih env rest s1))) (VsM.ResL.ok vs s2)) (exact h))
          (clear h)
          (revert h2) (generalize (ih env e s) x) (intro h2)
          (cases x
            (ok [v s1]
              (simp VsM.argsStep :at h2)
              (revert h2) (generalize (VsM.evArgs ih env rest s1) q :eq hq) (intro h2)
              (cases q
                (ok [vs1 s3]
                  (injection h2 hv hs) (rw (<- hv))
                  (change (Eq (Nat.succ (VsM.len vs1)) (Nat.succ (VsM.lenEs rest))))
                  (rw (ihr s1 vs1 s3 hq)) (try (rfl)))
                (stop [r1] (discriminate h2)))))
          (all (discriminate h2)))))

    ;; typed arguments are never stuck and never a stray recur
    (theorem VsM.typed_sane [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, hp (VsM.ProgOk p), n Nat, G VsM.Ctx,
                             env (List VsM.V), es VsM.Es]
      (forall [s VsM.S]
        (=> (VsM.AllTyped p G es) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (Eq (VsM.ResL.sane (VsM.evArgs (VsM.ev p g h sc n) env es s)) true)))
      (induction es
        (enil (intro s ht he hh) (rfl))
        (econs [e rest ihe ihr]
          (intro s ht he hh)
          (cases ht (intro [hx hrest]
            (cases hx (intro [t hx2]
              (cases hx2 (intro [r het]
                (have hpost (VsM.Post t r (VsM.S.heap s) (VsM.ev p g h sc n env e s))
                  (exact (VsM.sound_ev p g h sc hp n G e t r env s het he hh)))
                (change (Eq (VsM.ResL.sane (VsM.argsStep (VsM.ev p g h sc n env e s)
                                                         (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc n) env rest s1)))) true))
                (revert hpost) (generalize (VsM.ev p g h sc n env e s) x) (intro hpost)
                (cases x
                  (ok [v s1]
                    (cases hpost (intro [hv hpr]
                      (cases hpr (intro [hok hl]
                        (have hs1 (Eq (VsM.ResL.sane (VsM.evArgs (VsM.ev p g h sc n) env rest s1)) true)
                          (exact (ihr s1 hrest (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s1) hl env G he) hok)))
                        (simp VsM.argsStep)
                        (revert hs1) (generalize (VsM.evArgs (VsM.ev p g h sc n) env rest s1) q) (intro hs1)
                        (cases q (ok [vs s2] (rfl)) (stop [r1] (exact hs1))))))))
                  (recur [vs s1] (exfalso) (exact hpost))
                  (stuck [cls s1] (exfalso) (exact hpost)))
                (all (rfl)))))))))))

    ;; ── the source: count of the vector, over the arguments' evaluation R ──────────────────────────────────────────
    (def VsM.nb.src [es VsM.Es] VsM.E
      (VsM.E.prim VsM.Op.count (VsM.Es.econs (VsM.E.prim VsM.Op.vector es) VsM.Es.enil)))
    (def VsM.nb.srcF [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, R VsM.ResL] VsM.Res
      (VsM.ResL.bind
        (VsM.argsStep (VsM.ResL.bind R (fun [vs (List VsM.V), s1 VsM.S]
                                         (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc n) VsM.Op.vector vs
                                                                 (VsM.S.tick s1 VsM.Op.vector)))))
                      (fun [s1 VsM.S] (VsM.ResL.ok (the (List VsM.V) List.nil) s1)))
        (fun [vs (List VsM.V), s1 VsM.S]
          (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc (Nat.succ n)) VsM.Op.count vs (VsM.S.tick s1 VsM.Op.count))))))

    (theorem VsM.nb.src_eq [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), es VsM.Es, s VsM.S]
      (Eq (VsM.ev p g h sc (Nat.succ (Nat.succ n)) env (VsM.nb.src es) s)
          (VsM.nb.srcF p g h sc n (VsM.evArgs (VsM.ev p g h sc n) env es s)))
      (rfl))

    (theorem VsM.nb.srcF_ok [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, vs (List VsM.V), s VsM.S]
      (exists [v VsM.V] (exists [s4 VsM.S]
        (And (Eq (VsM.nb.srcF p g h sc n (VsM.ResL.ok vs s)) (VsM.Res.ok v s4))
          (And (Eq (VsM.observe (VsM.S.heap s4) v) (Option.some (VsM.D.dlong (Int.ofNat (VsM.len vs)))))
               (VsM.Quiet s s4)))))
      (have hv0 (exists [l Nat] (exists [s2 VsM.S] (exists [items (List VsM.V)]
              (And (Eq (VsM.op.vector vs (VsM.S.tick s VsM.Op.vector)) (VsM.Res.ok (VsM.V.vref l) s2))
                (And (Eq (VsM.blkAt (VsM.S.heap s2) l) (Option.some (VsM.B.bvec items)))
                  (And (Eq (VsM.len items) (VsM.len vs)) (VsM.Quiet (VsM.S.tick s VsM.Op.vector) s2)))))))
        (exact (VsM.vector_ok vs (VsM.S.tick s VsM.Op.vector))))
      (cases hv0 (intro [l h1]
        (cases h1 (intro [s2 h2]
          (cases h2 (intro [items h3]
            (cases h3 (intro [hv h4]
              (cases h4 (intro [hb h5]
                (cases h5 (intro [hlen hq]
                  (have hb2 (Eq (VsM.blkAt (VsM.S.heap (VsM.S.tick s2 VsM.Op.count)) l) (Option.some (VsM.B.bvec items)))
                    (rw (VsM.heap_tick s2 VsM.Op.count)) (exact hb))
                  (have hc0 (exists [v VsM.V] (exists [s4 VsM.S]
                          (And (Eq (VsM.Res.sink (VsM.op.count (VsM.V.vref l) (VsM.S.tick s2 VsM.Op.count))) (VsM.Res.ok v s4))
                            (And (Eq (VsM.observe (VsM.S.heap s4) v) (Option.some (VsM.D.dlong (Int.ofNat (VsM.len items)))))
                                 (VsM.Quiet (VsM.S.tick s2 VsM.Op.count) s4)))))
                    (exact (VsM.count_vec l (VsM.S.tick s2 VsM.Op.count) items hb2)))
                  (cases hc0 (intro [v k1]
                    (cases k1 (intro [s4 k2]
                      (cases k2 (intro [hc k3]
                        (cases k3 (intro [hobs hq2]
                          (exists v) (exists s4)
                          (constructor)
                          (next (simp VsM.nb.srcF VsM.ResL.bind VsM.argsStep VsM.prim)
                                (rw hv) (rw (VsM.Res.sink_ref l s2)) (simp VsM.args1) (rw hc) (try (rfl)))
                          (next (constructor)
                            (next (rw hobs) (rw hlen) (try (rfl)))
                            (next (exact (VsM.Quiet.trans s (VsM.S.tick s2 VsM.Op.count) s4
                                           (VsM.Quiet.trans s s2 (VsM.S.tick s2 VsM.Op.count)
                                             (VsM.Quiet.trans s (VsM.S.tick s VsM.Op.vector) s2 (VsM.Quiet.tick s VsM.Op.vector) hq)
                                             (VsM.Quiet.tick s2 VsM.Op.count))
                                           hq2)))))))))))))))))))))))))

    (theorem VsM.nb.srcF_stop [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, r VsM.Res,
                               hok (Eq (VsM.Res.okB r) false)]
      (Eq (VsM.nb.srcF p g h sc n (VsM.ResL.stop r)) r)
      (cases r (ok [v s] (discriminate hok)))
      (all (rfl)))

    ;; ── the target: the arguments in sequence, then the literal ────────────────────────────────────────────────────
    ;; with fuel to spare, the sequence answers what the arguments' evaluation R answers, then the literal
    (theorem VsM.nb.chain_up [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, env (List VsM.V), c VsM.V, n Nat, m Nat,
                              hle (VsM.EvalFn.le (VsM.ev p g h sc n) (VsM.ev p g h sc m)), es VsM.Es]
      (forall [s VsM.S]
        (=> (Eq (VsM.ResL.fin (VsM.evArgs (VsM.ev p g h sc n) env es s)) true)
            (Eq (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs es)) env (VsM.seqAll es (VsM.E.lit c)) s)
                (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc n) env es s) (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.ok c s1))))))
      (induction es
        (enil (intro s hf) (rfl))
        (econs [e rest ihe ihr]
          (intro s hf)
          (have hle2 (VsM.EvalFn.le (VsM.ev p g h sc n) (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs rest))))
            (exact (VsM.EvalFn.le.trans (VsM.ev p g h sc n) (VsM.ev p g h sc m)
                     (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs rest))) hle
                     (VsM.EvalFn.le.trans (VsM.ev p g h sc m) (VsM.ev p g h sc (Nat.succ m))
                       (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs rest)))
                       (VsM.ev_mono p g h sc m) (VsM.ev_mono_add p g h sc (Nat.succ m) (VsM.lenEs rest))))))
          (have hf2 (Eq (VsM.ResL.fin (VsM.argsStep (VsM.ev p g h sc n env e s)
                                                    (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc n) env rest s1)))) true)
            (exact hf))
          (change (Eq (VsM.Res.bind (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs rest)) env e s)
                                    (fun [v VsM.V, s1 VsM.S]
                                      (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs rest)) env (VsM.seqAll rest (VsM.E.lit c)) s1)))
                      (VsM.ResL.bind (VsM.argsStep (VsM.ev p g h sc n env e s)
                                                   (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc n) env rest s1)))
                                     (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.ok c s1)))))
          (have hr (=> (Eq (VsM.Res.fin (VsM.ev p g h sc n env e s)) true)
                       (Eq (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs rest)) env e s) (VsM.ev p g h sc n env e s)))
            (exact (hle2 env e s)))
          (clear hf)
          (revert hf2)
          (generalize (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs rest)) env e s) r2)
          (generalize (VsM.ev p g h sc n env e s) r)
          (intro hf2 hr)
          (cases r
            (ok [v s1]
              (have hx (Eq (VsM.Res.fin (VsM.Res.ok v s1)) true) (rfl)) (rw (hr hx))
              (simp VsM.Res.bind VsM.argsStep) (simp VsM.argsStep :at hf2)
              (have hih (=> (Eq (VsM.ResL.fin (VsM.evArgs (VsM.ev p g h sc n) env rest s1)) true)
                            (Eq (VsM.ev p g h sc (Nat.add (Nat.succ m) (VsM.lenEs rest)) env (VsM.seqAll rest (VsM.E.lit c)) s1)
                                (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc n) env rest s1)
                                               (fun [vs (List VsM.V), s2 VsM.S] (VsM.Res.ok c s2)))))
                (exact (ihr s1)))
              (revert hf2) (generalize (VsM.evArgs (VsM.ev p g h sc n) env rest s1) q) (intro hf2 hr hx hih)
              (cases q
                (ok [vs s2] (have hy (Eq (VsM.ResL.fin (VsM.ResL.ok vs s2)) true) (rfl)) (exact (hih hy)))
                (stop [r1] (exact (hih hf2)))))
            (thrown [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.thrown v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
            (recur [vs s1] (have hx (Eq (VsM.Res.fin (VsM.Res.recur vs s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
            (timeout [s1] (discriminate hf2))
            (noclaim [why s1] (have hx (Eq (VsM.Res.fin (VsM.Res.noclaim why s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
            (stuck [cls s1] (have hx (Eq (VsM.Res.fin (VsM.Res.stuck cls s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))))))

    ;; whenever the sequence finishes, it answers what the arguments' evaluation at any larger fuel answers, then the literal
    (theorem VsM.nb.chain_down [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, env (List VsM.V), c VsM.V, n0 Nat,
                                es VsM.Es]
      (forall [s VsM.S, N Nat]
        (=> (VsM.EvalFn.le (VsM.ev p g h sc N) (VsM.ev p g h sc n0))
            (Eq (VsM.Res.fin (VsM.ev p g h sc N env (VsM.seqAll es (VsM.E.lit c)) s)) true)
            (Eq (VsM.ev p g h sc N env (VsM.seqAll es (VsM.E.lit c)) s)
                (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc n0) env es s) (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.ok c s1))))))
      (induction es
        (enil (intro s N hle hf) (cases N (zero (discriminate hf)) (succ [N1] (rfl))))
        (econs [e rest ihe ihr]
          (intro s N hle hf)
          (cases N
            (zero (discriminate hf))
            (succ [N1]
              (have hle1 (VsM.EvalFn.le (VsM.ev p g h sc N1) (VsM.ev p g h sc n0))
                (exact (VsM.EvalFn.le.trans (VsM.ev p g h sc N1) (VsM.ev p g h sc (Nat.succ N1)) (VsM.ev p g h sc n0)
                         (VsM.ev_mono p g h sc N1) hle)))
              (have hf2 (Eq (VsM.Res.fin (VsM.Res.bind (VsM.ev p g h sc N1 env e s)
                                                       (fun [v VsM.V, s1 VsM.S]
                                                         (VsM.ev p g h sc N1 env (VsM.seqAll rest (VsM.E.lit c)) s1)))) true)
                (exact hf))
              (change (Eq (VsM.Res.bind (VsM.ev p g h sc N1 env e s)
                                        (fun [v VsM.V, s1 VsM.S] (VsM.ev p g h sc N1 env (VsM.seqAll rest (VsM.E.lit c)) s1)))
                          (VsM.ResL.bind (VsM.argsStep (VsM.ev p g h sc n0 env e s)
                                                       (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc n0) env rest s1)))
                                         (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.ok c s1)))))
              (have hr (=> (Eq (VsM.Res.fin (VsM.ev p g h sc N1 env e s)) true)
                           (Eq (VsM.ev p g h sc n0 env e s) (VsM.ev p g h sc N1 env e s)))
                (exact (hle1 env e s)))
              (clear hf)
              (revert hf2)
              (generalize (VsM.ev p g h sc n0 env e s) r0)
              (generalize (VsM.ev p g h sc N1 env e s) r)
              (intro hf2 hr)
              (cases r
                (ok [v s1]
                  (have hx (Eq (VsM.Res.fin (VsM.Res.ok v s1)) true) (rfl)) (rw (hr hx))
                  (simp VsM.Res.bind VsM.argsStep) (simp VsM.Res.bind :at hf2)
                  (have hih (Eq (VsM.ev p g h sc N1 env (VsM.seqAll rest (VsM.E.lit c)) s1)
                                (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc n0) env rest s1)
                                               (fun [vs (List VsM.V), s2 VsM.S] (VsM.Res.ok c s2))))
                    (exact (ihr s1 N1 hle1 hf2)))
                  (rw hih)
                  (generalize (VsM.evArgs (VsM.ev p g h sc n0) env rest s1) q)
                  (cases q (ok [vs s2] (rfl)) (stop [r1] (rfl))))
                (thrown [v s1] (have hx (Eq (VsM.Res.fin (VsM.Res.thrown v s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
                (recur [vs s1] (have hx (Eq (VsM.Res.fin (VsM.Res.recur vs s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
                (timeout [s1] (discriminate hf2))
                (noclaim [why s1] (have hx (Eq (VsM.Res.fin (VsM.Res.noclaim why s1)) true) (rfl)) (rw (hr hx)) (try (rfl)))
                (stuck [cls s1] (have hx (Eq (VsM.Res.fin (VsM.Res.stuck cls s1)) true) (rfl)) (rw (hr hx))
                                (try (rfl)))))))))

    ;; group 3: the never-build rule keeps the program's meaning, and with it rewrite soundness for every rule that applies
    (theorem VsM.nb.sound [p VsM.Prog, G VsM.Ctx, es VsM.Es, hp (VsM.ProgOk p), ht (VsM.AllTyped p G es)]
      (VsM.Equiv p G (VsM.nb.src es) (VsM.seqAll es (VsM.E.lit (VsM.V.vlong (Int.ofNat (VsM.lenEs es))))))
      (intro g h sc env H he hh)
      (constructor)
      ;; an answer of the source is the target's, at more fuel
      (next
        (intro n o heq)
        (simp VsM.eval :at heq)
        (cases n
          (zero (discriminate heq))
          (succ [n1]
            (cases n1
              (zero (discriminate heq))
              (succ [n]
                (rw (VsM.nb.src_eq p g h sc n env es (VsM.S.mk H VsM.Cost.zero List.nil)) :at heq)
                (have hok0 (forall [r VsM.Res]
                             (=> (Eq (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) (VsM.ResL.stop r))
                                 (Eq (VsM.Res.okB r) false)))
                  (intro r hr)
                  (exact (VsM.evArgs_stop_notok (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil) r hr)))
                (have hlen (forall [vs (List VsM.V), s1 VsM.S]
                             (=> (Eq (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) (VsM.ResL.ok vs s1))
                                 (Eq (VsM.len vs) (VsM.lenEs es))))
                  (intro vs s1 hr)
                  (exact (VsM.evArgs_ok_len (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil) vs s1 hr)))
                (have hup (=> (Eq (VsM.ResL.fin (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) true)
                              (Eq (VsM.ev p g h sc (Nat.add (Nat.succ n) (VsM.lenEs es)) env
                                          (VsM.seqAll es (VsM.E.lit (VsM.V.vlong (Int.ofNat (VsM.lenEs es)))))
                                          (VsM.S.mk H VsM.Cost.zero List.nil))
                                  (VsM.ResL.bind (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))
                                                 (fun [vs (List VsM.V), s1 VsM.S]
                                                   (VsM.Res.ok (VsM.V.vlong (Int.ofNat (VsM.lenEs es))) s1)))))
                  (exact (VsM.nb.chain_up p g h sc env (VsM.V.vlong (Int.ofNat (VsM.lenEs es))) n n
                            (VsM.EvalFn.le.refl (VsM.ev p g h sc n)) es (VsM.S.mk H VsM.Cost.zero List.nil))))
                (revert heq)
                (generalize (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) R)
                (intro heq hok0 hlen hup)
                (cases R
                  (ok [vs s1]
                    (have hrefl (Eq (VsM.ResL.ok vs s1) (VsM.ResL.ok vs s1)) (rfl))
                    (have hs0 (exists [v VsM.V] (exists [s4 VsM.S]
                            (And (Eq (VsM.nb.srcF p g h sc n (VsM.ResL.ok vs s1)) (VsM.Res.ok v s4))
                              (And (Eq (VsM.observe (VsM.S.heap s4) v) (Option.some (VsM.D.dlong (Int.ofNat (VsM.len vs)))))
                                   (VsM.Quiet s1 s4)))))
                      (exact (VsM.nb.srcF_ok p g h sc n vs s1)))
                    (cases hs0 (intro [v k1]
                      (cases k1 (intro [s4 k2]
                        (cases k2 (intro [hv k3]
                          (cases k3 (intro [hobs hq]
                            (rw hv :at heq)
                            (simp VsM.Res.toAns :at heq)
                            (injection heq ho) (rw (<- ho))
                            (have hy (Eq (VsM.ResL.fin (VsM.ResL.ok vs s1)) true) (rfl))
                            (exists (Nat.add (Nat.succ n) (VsM.lenEs es)))
                            (exists (VsM.Out.mk (VsM.R.ok (VsM.V.vlong (Int.ofNat (VsM.lenEs es)))) (VsM.S.heap s1) (VsM.S.cost s1)
                                                (VsM.rev (VsM.S.trace s1))))
                            (constructor)
                            (next (simp VsM.eval) (rw (hup hy)) (try (rfl)))
                            (next (simp VsM.Out.obs VsM.R.isOk VsM.R.val VsM.Out.r VsM.Out.heap VsM.Out.trace)
                                  (rw hobs) (rw (hlen vs s1 hrefl))
                                  (rw (VsM.obs_long (VsM.S.heap s1) (Int.ofNat (VsM.lenEs es))))
                                  (rw (VsM.Quiet.rev s1 s4 hq)) (try (rfl))))))))))))
                  (stop [r1]
                    (have hok (Eq (VsM.Res.okB r1) false)
                      (have hrefl (Eq (VsM.ResL.stop r1) (VsM.ResL.stop r1)) (rfl))
                      (exact (hok0 r1 hrefl)))
                    (rw (VsM.nb.srcF_stop p g h sc n r1 hok) :at heq)
                    (cases r1
                      (ok [v s1] (discriminate hok))
                      (thrown [v s1]
                        (have hy (Eq (VsM.ResL.fin (VsM.ResL.stop (VsM.Res.thrown v s1))) true) (rfl))
                        (exists (Nat.add (Nat.succ n) (VsM.lenEs es))) (exists o)
                        (constructor)
                        (next (simp VsM.eval) (rw (hup hy)) (exact heq))
                        (next (rfl))))
                    (all (discriminate heq)))))))))
      (next
        (constructor)
        ;; an answer of the target is the source's, at more fuel
        (next
          (intro n o heq)
          (simp VsM.eval :at heq)
          (have hf (Eq (VsM.Res.fin (VsM.ev p g h sc n env (VsM.seqAll es (VsM.E.lit (VsM.V.vlong (Int.ofNat (VsM.lenEs es)))))
                                            (VsM.S.mk H VsM.Cost.zero List.nil))) true)
            (exact (VsM.Res.done_fin (VsM.ev p g h sc n env (VsM.seqAll es (VsM.E.lit (VsM.V.vlong (Int.ofNat (VsM.lenEs es)))))
                                             (VsM.S.mk H VsM.Cost.zero List.nil)) o heq)))
          (rw (VsM.nb.chain_down p g h sc env (VsM.V.vlong (Int.ofNat (VsM.lenEs es))) n es (VsM.S.mk H VsM.Cost.zero List.nil) n
                                 (VsM.EvalFn.le.refl (VsM.ev p g h sc n)) hf) :at heq) (clear hf)
          (have hok0 (forall [r VsM.Res]
                       (=> (Eq (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) (VsM.ResL.stop r))
                           (Eq (VsM.Res.okB r) false)))
            (intro r hr)
            (exact (VsM.evArgs_stop_notok (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil) r hr)))
          (have hlen (forall [vs (List VsM.V), s1 VsM.S]
                       (=> (Eq (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) (VsM.ResL.ok vs s1))
                           (Eq (VsM.len vs) (VsM.lenEs es))))
            (intro vs s1 hr)
            (exact (VsM.evArgs_ok_len (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil) vs s1 hr)))
          (have hsrc (Eq (VsM.ev p g h sc (Nat.succ (Nat.succ n)) env (VsM.nb.src es) (VsM.S.mk H VsM.Cost.zero List.nil))
                         (VsM.nb.srcF p g h sc n (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))))
            (exact (VsM.nb.src_eq p g h sc n env es (VsM.S.mk H VsM.Cost.zero List.nil))))
          (revert heq)
          (generalize (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) R)
          (intro heq hok0 hlen hsrc)
          (cases R
            (ok [vs s1]
              (have hrefl (Eq (VsM.ResL.ok vs s1) (VsM.ResL.ok vs s1)) (rfl))
              (simp VsM.ResL.bind VsM.Res.toAns :at heq) (injection heq ho) (rw (<- ho))
              (have hs0 (exists [v VsM.V] (exists [s4 VsM.S]
                      (And (Eq (VsM.nb.srcF p g h sc n (VsM.ResL.ok vs s1)) (VsM.Res.ok v s4))
                        (And (Eq (VsM.observe (VsM.S.heap s4) v) (Option.some (VsM.D.dlong (Int.ofNat (VsM.len vs)))))
                             (VsM.Quiet s1 s4)))))
                (exact (VsM.nb.srcF_ok p g h sc n vs s1)))
              (cases hs0 (intro [v k1]
                (cases k1 (intro [s4 k2]
                  (cases k2 (intro [hv k3]
                    (cases k3 (intro [hobs hq]
                      (exists (Nat.succ (Nat.succ n)))
                      (exists (VsM.Out.mk (VsM.R.ok v) (VsM.S.heap s4) (VsM.S.cost s4) (VsM.rev (VsM.S.trace s4))))
                      (constructor)
                      (next (simp VsM.eval) (rw hsrc) (rw hv) (try (rfl)))
                      (next (simp VsM.Out.obs VsM.R.isOk VsM.R.val VsM.Out.r VsM.Out.heap VsM.Out.trace)
                            (rw hobs) (rw (hlen vs s1 hrefl))
                            (rw (VsM.obs_long (VsM.S.heap s1) (Int.ofNat (VsM.lenEs es))))
                            (rw (VsM.Quiet.rev s1 s4 hq)) (try (rfl))))))))))))
            (stop [r1]
              (have hok (Eq (VsM.Res.okB r1) false)
                (have hrefl (Eq (VsM.ResL.stop r1) (VsM.ResL.stop r1)) (rfl))
                (exact (hok0 r1 hrefl)))
              (exists (Nat.succ (Nat.succ n))) (exists o)
              (constructor)
              (next (simp VsM.eval) (rw hsrc) (rw (VsM.nb.srcF_stop p g h sc n r1 hok)) (exact heq))
              (next (rfl)))))
        ;; neither side is stuck
        (next
          (intro n cls tr)
          (constructor)
          (next
            (intro hs) (simp VsM.eval :at hs)
            (cases n
              (zero (discriminate hs))
              (succ [n1]
                (cases n1
                  (zero (discriminate hs))
                  (succ [n]
                    (rw (VsM.nb.src_eq p g h sc n env es (VsM.S.mk H VsM.Cost.zero List.nil)) :at hs)
                    (have hsane (Eq (VsM.ResL.sane (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) true)
                      (exact (VsM.typed_sane p g h sc hp n G env es (VsM.S.mk H VsM.Cost.zero List.nil) ht he hh)))
                    (have hok0 (forall [r VsM.Res]
                                 (=> (Eq (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) (VsM.ResL.stop r))
                                     (Eq (VsM.Res.okB r) false)))
                      (intro r hr)
                      (exact (VsM.evArgs_stop_notok (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil) r hr)))
                    (revert hs)
                    (generalize (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) R)
                    (intro hs hsane hok0)
                    (cases R
                      (ok [vs s1]
                        (have hs0 (exists [v VsM.V] (exists [s4 VsM.S]
                                (And (Eq (VsM.nb.srcF p g h sc n (VsM.ResL.ok vs s1)) (VsM.Res.ok v s4))
                                  (And (Eq (VsM.observe (VsM.S.heap s4) v) (Option.some (VsM.D.dlong (Int.ofNat (VsM.len vs)))))
                                       (VsM.Quiet s1 s4)))))
                          (exact (VsM.nb.srcF_ok p g h sc n vs s1)))
                        (cases hs0 (intro [v k1]
                          (cases k1 (intro [s4 k2]
                            (cases k2 (intro [hv k3]
                              (rw hv :at hs) (discriminate hs))))))))
                      (stop [r1]
                        (have hok (Eq (VsM.Res.okB r1) false)
                          (have hrefl (Eq (VsM.ResL.stop r1) (VsM.ResL.stop r1)) (rfl))
                          (exact (hok0 r1 hrefl)))
                        (rw (VsM.nb.srcF_stop p g h sc n r1 hok) :at hs)
                        (cases r1
                          (recur [vs s1] (discriminate hsane))
                          (stuck [c s1] (discriminate hsane)))
                        (all (discriminate hs)))))))))
          (next
            (intro hs) (simp VsM.eval :at hs)
            (have hf (Eq (VsM.Res.fin (VsM.ev p g h sc n env (VsM.seqAll es (VsM.E.lit (VsM.V.vlong (Int.ofNat (VsM.lenEs es)))))
                                              (VsM.S.mk H VsM.Cost.zero List.nil))) true)
              (exact (VsM.Res.stuck_fin (VsM.ev p g h sc n env (VsM.seqAll es (VsM.E.lit (VsM.V.vlong (Int.ofNat (VsM.lenEs es)))))
                                                (VsM.S.mk H VsM.Cost.zero List.nil)) cls tr hs)))
            (rw (VsM.nb.chain_down p g h sc env (VsM.V.vlong (Int.ofNat (VsM.lenEs es))) n es (VsM.S.mk H VsM.Cost.zero List.nil) n
                                   (VsM.EvalFn.le.refl (VsM.ev p g h sc n)) hf) :at hs) (clear hf)
            (have hsane (Eq (VsM.ResL.sane (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) true)
              (exact (VsM.typed_sane p g h sc hp n G env es (VsM.S.mk H VsM.Cost.zero List.nil) ht he hh)))
            (revert hs)
            (generalize (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) R)
            (intro hs hsane)
            (cases R
              (ok [vs s1] (discriminate hs))
              (stop [r1]
                (cases r1
                  (recur [vs s1] (discriminate hsane))
                  (stuck [c s1] (discriminate hsane)))
                (all (discriminate hs))))))))

    ;; group 3, the reuse rule: (conj (vector a …) x) and (persistent! (conj! (transient (vector a …)) x)) answer the same
    ;; observation (VsM.ru.sound), and with it group 2's VsM.owned_update_unobservable
    ;; ── holds: no host event ─────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.ru.Quiet.fold [ls (List Nat)] (forall [s VsM.S] (VsM.Quiet s (VsM.foldS VsM.hold ls s)))
      (induction ls
        (nil (intro s) (exact (VsM.Quiet.refl s)))
        (cons [l t ih] (intro s)
          (exact (VsM.Quiet.trans s (VsM.hold s l) (VsM.foldS VsM.hold t (VsM.hold s l)) (VsM.Quiet.hold s l) (ih (VsM.hold s l)))))))

    (theorem VsM.ru.Qt [a VsM.S, b VsM.S, o VsM.Op, h (VsM.Quiet (VsM.S.tick a o) b)] (VsM.Quiet a b)
      (exact (VsM.Quiet.trans a (VsM.S.tick a o) b (VsM.Quiet.tick a o) h)))

    ;; ── allocation ─────────────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.ru.alloc_ok_at [cells (List (Prod Nat VsM.Cell)), next Nat, epoch Nat, scopes (List VsM.Scope), newc VsM.Cell,
                                 k Nat, hok (VsM.Fresh (VsM.Heap.mk cells next epoch scopes)),
                                 hk (Eq (Nat.ble (Nat.succ next) k) true)]
      (Eq (VsM.ru.cb (if (Nat.beq next k) (Option.some newc) (VsM.cellAt cells k))) (the (Option VsM.B) Option.none))
      (rw (VsM.ru.ble_beq next k hk))
      (exact (hok k (VsM.ru.ble_weak next k hk))))

    (theorem VsM.ru.alloc_le_at [cells (List (Prod Nat VsM.Cell)), next Nat, epoch Nat, scopes (List VsM.Scope), newc VsM.Cell,
                                 k Nat, b0 VsM.B, hok (VsM.Fresh (VsM.Heap.mk cells next epoch scopes)),
                                 hb (Eq (VsM.blkAt (VsM.Heap.mk cells next epoch scopes) k) (Option.some b0))]
      (forall [bq Bool] (=> (Eq (Nat.beq next k) bq)
        (Eq (VsM.ru.cb (if bq (Option.some newc) (VsM.cellAt cells k))) (Option.some b0))))
      (intro bq hbq)
      (cases bq
        (true
          (have e (Eq next k) (exact (VsM.ru.beq_eq next k hbq)))
          (have hn (Eq (VsM.blkAt (VsM.Heap.mk cells next epoch scopes) k) (the (Option VsM.B) Option.none))
            (exact (hok k (VsM.ru.ble_of_eq next k e))))
          (rw hn :at hb) (discriminate hb))
        (false (exact hb))))

    (theorem VsM.ru.alloc [s VsM.S, b VsM.B, hok (VsM.HeapOk (VsM.S.heap s))]
      (And (VsM.HeapOk (VsM.S.heap (VsM.aS (VsM.alloc s b))))
        (And (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap (VsM.aS (VsM.alloc s b))))
             (Eq (VsM.Heap.next (VsM.S.heap (VsM.aS (VsM.alloc s b)))) (Nat.succ (VsM.aL (VsM.alloc s b))))))
      (cases s (mk [H c tr]
        (cases H (mk [cells next epoch scopes]
          (have hf (VsM.Fresh (VsM.Heap.mk cells next epoch scopes))
            (exact (VsM.HeapOk.fresh (VsM.Heap.mk cells next epoch scopes) hok)))
          (have hp2 (And (VsM.FreedZero (VsM.Heap.mk (List.cons (Prod.mk next (VsM.Cell.mk b (VsM.classOf b) 0 VsM.St.live
                                                                                          (VsM.isNil scopes)))
                                                               cells)
                                                    (Nat.succ next) epoch (VsM.logAlloc scopes next)))
                         (VsM.Flushed (VsM.Heap.mk (List.cons (Prod.mk next (VsM.Cell.mk b (VsM.classOf b) 0 VsM.St.live
                                                                                        (VsM.isNil scopes)))
                                                             cells)
                                                  (Nat.succ next) epoch (VsM.logAlloc scopes next))))
            (exact (VsM.alloc_fzq cells next epoch scopes (VsM.logAlloc scopes next) (Nat.succ next) b (VsM.classOf b)
                                  (VsM.isNil scopes) hok)))
          (cases hp2 (intro [hz2 hq2]
            (constructor)
            (next
              (constructor)
              (next (intro k hk)
                (exact (VsM.ru.alloc_ok_at cells next epoch scopes (VsM.Cell.mk b (VsM.classOf b) 0 VsM.St.live (VsM.isNil scopes))
                                           k hf hk)))
              (exact (And.intro hz2 hq2)))
            (constructor)
            (next (intro k b0 hb)
              (have hrf (Eq (Nat.beq next k) (Nat.beq next k)) (rfl))
              (exact (VsM.ru.alloc_le_at cells next epoch scopes (VsM.Cell.mk b (VsM.classOf b) 0 VsM.St.live (VsM.isNil scopes))
                                         k b0 hf hb (Nat.beq next k) hrf)))
            (rfl))))))))

    ;; a block made: it is at its location, the heap only grew, the next location is past it, and no host call was made
    (theorem VsM.ru.retBlock_at [s VsM.S, b VsM.B, hok (VsM.HeapOk (VsM.S.heap s))]
      (exists [l Nat] (exists [s1 VsM.S]
        (And (Eq (VsM.retBlock s b) (VsM.Res.ok (VsM.V.vref l) s1))
         (And (Eq (VsM.blkAt (VsM.S.heap s1) l) (Option.some b))
          (And (VsM.HeapOk (VsM.S.heap s1))
           (And (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1))
            (And (Eq (VsM.Heap.next (VsM.S.heap s1)) (Nat.succ l)) (VsM.Quiet s s1))))))))
      (have ha (And (VsM.HeapOk (VsM.S.heap (VsM.aS (VsM.alloc s b))))
                 (And (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap (VsM.aS (VsM.alloc s b))))
                      (Eq (VsM.Heap.next (VsM.S.heap (VsM.aS (VsM.alloc s b)))) (Nat.succ (VsM.aL (VsM.alloc s b))))))
        (exact (VsM.ru.alloc s b hok)))
      (have hat (Eq (VsM.blkAt (VsM.S.heap (VsM.aS (VsM.alloc s b))) (VsM.aL (VsM.alloc s b))) (Option.some b))
        (exact (VsM.alloc_at s b)))
      (have hq (VsM.Quiet s (VsM.aS (VsM.alloc s b))) (exact (VsM.Quiet.alloc s b)))
      (have hre (Eq (VsM.retBlock s b) (VsM.Res.ofProd (match (VsM.alloc s b) ((mk l s1) (Prod.mk (VsM.V.vref l) s1)))))
        (rfl))
      (revert ha)
      (generalize (VsM.alloc s b) a)
      (intro ha hat hq hre)
      (cases a (mk [l s1]
        (cases ha (intro [hok1 hr] (cases hr (intro [hle1 hn1]
          (exists l) (exists s1)
          (constructor) (next (rw hre) (try (rfl)))
          (constructor) (next (exact hat))
          (constructor) (next (exact hok1))
          (constructor) (next (exact hle1))
          (constructor) (next (exact hn1))
          (exact hq))))))))

    ;; ── location-free values: a scalar, or a reference to a box of one ─────────────────────────────────────────────────
    (defrec VsM.ru.PlainL [H VsM.Heap] (vs (List VsM.V)) [xs (List VsM.D)] Prop
      (nil (match xs (nil True) ((cons d t) False)))
      ((cons v t) (match xs (nil False) ((cons d u) (And (VsM.ru.Plain H v d) (rec t u))))))
    (defrec VsM.ru.toDs [] (xs (List VsM.D)) [] VsM.Ds
      (nil VsM.Ds.dsnil)
      ((cons d t) (VsM.Ds.dscons d (rec t))))
    ;; the boxes of H are boxes of H2
    (def VsM.ru.BoxLe [H VsM.Heap, H2 VsM.Heap] Prop
      (forall [l Nat, u VsM.V]
        (=> (Eq (VsM.blkAt H l) (Option.some (VsM.B.bbox u))) (Eq (VsM.blkAt H2 l) (Option.some (VsM.B.bbox u))))))

    (theorem VsM.ru.BoxLe.refl [H VsM.Heap] (VsM.ru.BoxLe H H) (intro l u h) (exact h))
    (theorem VsM.ru.BoxLe.trans [A VsM.Heap, B VsM.Heap, C VsM.Heap, hab (VsM.ru.BoxLe A B), hbc (VsM.ru.BoxLe B C)]
      (VsM.ru.BoxLe A C)
      (intro l u h) (exact (hbc l u (hab l u h))))
    (theorem VsM.ru.BoxLe.of_le [H VsM.Heap, H2 VsM.Heap, hle (VsM.HeapLe H H2)] (VsM.ru.BoxLe H H2)
      (intro l u h) (exact (hle l (VsM.B.bbox u) h)))

    (theorem VsM.ru.Plain.mono [H VsM.Heap, H2 VsM.Heap, hb (VsM.ru.BoxLe H H2), v VsM.V, d VsM.D, h (VsM.ru.Plain H v d)]
      (VsM.ru.Plain H2 v d)
      (cases v
        (vref [l]
          (cases h (intro [u hu]
            (cases hu (intro [h1 h2]
              (exists u) (constructor) (next (exact (hb l u h1))) (exact h2))))))
        (vkw [y] (exact h))
        (vsym [y] (exact h)))
      (all (exact h)))

    (theorem VsM.ru.PlainL.mono [H VsM.Heap, H2 VsM.Heap, hb (VsM.ru.BoxLe H H2), vs (List VsM.V)]
      (forall [xs (List VsM.D)] (=> (VsM.ru.PlainL H vs xs) (VsM.ru.PlainL H2 vs xs)))
      (induction vs
        (nil (intro xs h) (exact h))
        (cons [v t ih] (intro xs h)
          (cases xs
            (nil (exfalso) (exact h))
            (cons [d u]
              (cases h (intro [hv hr]
                (exact (And.intro (VsM.ru.Plain.mono H H2 hb v d hv) (ih u hr))))))))))

    (theorem VsM.ru.PlainL.snoc [H VsM.Heap, v VsM.V, d VsM.D, hv (VsM.ru.Plain H v d), items (List VsM.V)]
      (forall [xs (List VsM.D)]
        (=> (VsM.ru.PlainL H items xs)
            (VsM.ru.PlainL H (VsM.append items (List.cons v List.nil)) (VsM.append xs (List.cons d List.nil)))))
      (induction items
        (nil (intro xs h)
          (cases xs
            (nil (exact (And.intro hv True.intro)))
            (cons [d2 u] (exfalso) (exact h))))
        (cons [w t ih] (intro xs h)
          (cases xs
            (nil (exfalso) (exact h))
            (cons [d2 u]
              (cases h (intro [hw hr]
                (exact (And.intro hw (ih u hr))))))))))

    (theorem VsM.ru.obs_scal [H VsM.Heap, j Nat, v VsM.V, d VsM.D, h (Eq (VsM.ru.scal v) (Option.some d))]
      (Eq (VsM.observeN H (Nat.succ j) v) (Option.some d))
      (cases v
        (vref [l] (discriminate h))
        (vkw [y] (exact h))
        (vsym [y] (exact h)))
      (all (exact h)))

    (def VsM.ru.refStep [o (Option VsM.B), f (=> VsM.V (Option VsM.D))] (Option VsM.D)
      (match o (none Option.none) ((some b) (VsM.observeB f b))))

    (theorem VsM.ru.obsN_ref [H VsM.Heap, l Nat, j Nat, b VsM.B, hb (Eq (VsM.blkAt H l) (Option.some b))]
      (Eq (VsM.observeN H (Nat.succ j) (VsM.V.vref l)) (VsM.observeB (VsM.observeN H j) b))
      (change (Eq (VsM.ru.refStep (VsM.blkAt H l) (VsM.observeN H j)) (VsM.observeB (VsM.observeN H j) b)))
      (rw hb) (try (rfl)))

    (theorem VsM.ru.obs_plain [H VsM.Heap, j Nat, v VsM.V, d VsM.D, h (VsM.ru.Plain H v d)]
      (Eq (VsM.observeN H (Nat.succ (Nat.succ j)) v) (Option.some d))
      (cases v
        (vref [l]
          (cases h (intro [u hu]
            (cases hu (intro [hb hs]
              (rw (VsM.ru.obsN_ref H l (Nat.succ j) (VsM.B.bbox u) hb))
              (exact (VsM.ru.obs_scal H j u d hs)))))))
        (vkw [y] (exact h))
        (vsym [y] (exact h)))
      (all (exact h)))

    (def VsM.ru.olStep [o (Option VsM.D), r (Option VsM.Ds)] (Option VsM.Ds)
      (match o (none Option.none) ((some d) (match r (none Option.none) ((some ds) (Option.some (VsM.Ds.dscons d ds)))))))

    (theorem VsM.ru.obsList_plain [H VsM.Heap, j Nat, vs (List VsM.V)]
      (forall [xs (List VsM.D)]
        (=> (VsM.ru.PlainL H vs xs)
            (Eq (VsM.obsList (VsM.observeN H (Nat.succ (Nat.succ j))) vs) (Option.some (VsM.ru.toDs xs)))))
      (induction vs
        (nil (intro xs h)
          (cases xs (nil (rfl)) (cons [d t] (exfalso) (exact h))))
        (cons [v t ih] (intro xs h)
          (cases xs
            (nil (exfalso) (exact h))
            (cons [d u]
              (cases h (intro [hv hr]
                (change (Eq (VsM.ru.olStep (VsM.observeN H (Nat.succ (Nat.succ j)) v)
                                           (VsM.obsList (VsM.observeN H (Nat.succ (Nat.succ j))) t))
                            (Option.some (VsM.Ds.dscons d (VsM.ru.toDs u)))))
                (rw (VsM.ru.obs_plain H j v d hv))
                (rw (ih u hr))
                (try (rfl)))))))))

    (theorem VsM.ru.obs_vec [H VsM.Heap, l Nat, items (List VsM.V), xs (List VsM.D), m Nat,
                             hb (Eq (VsM.blkAt H l) (Option.some (VsM.B.bvec items))), hp (VsM.ru.PlainL H items xs),
                             hn (Eq (VsM.Heap.next H) (Nat.succ m))]
      (Eq (VsM.observe H (VsM.V.vref l)) (Option.some (VsM.D.dvec (VsM.ru.toDs xs))))
      (change (Eq (VsM.observeN H (Nat.succ (Nat.succ (VsM.Heap.next H))) (VsM.V.vref l))
                  (Option.some (VsM.D.dvec (VsM.ru.toDs xs)))))
      (rw hn)
      (rw (VsM.ru.obsN_ref H l (Nat.succ (Nat.succ m)) (VsM.B.bvec items) hb))
      (change (Eq (VsM.optD VsM.D.dvec (VsM.obsList (VsM.observeN H (Nat.succ (Nat.succ m))) items))
                  (Option.some (VsM.D.dvec (VsM.ru.toDs xs)))))
      (rw (VsM.ru.obsList_plain H m items xs hp))
      (try (rfl)))

    ;; ── a slot: a plain value stays plain, the heap only grows ─────────────────────────────────────────────────────────
    (def VsM.ru.pV [q (Prod VsM.V VsM.S)] VsM.V (match q ((mk v s) v)))
    (def VsM.ru.SlotOk [s VsM.S, q (Prod VsM.V VsM.S), d VsM.D] Prop
      (And (VsM.ru.Plain (VsM.S.heap (VsM.pS q)) (VsM.ru.pV q) d)
           (And (VsM.HeapOk (VsM.S.heap (VsM.pS q))) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap (VsM.pS q))))))
    (def VsM.ru.SlotsOk [s VsM.S, q (Prod (List VsM.V) VsM.S), xs (List VsM.D)] Prop
      (And (VsM.ru.PlainL (VsM.S.heap (VsM.qS q)) (VsM.qV q) xs)
           (And (VsM.HeapOk (VsM.S.heap (VsM.qS q))) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap (VsM.qS q))))))

    (theorem VsM.ru.inl [s VsM.S, v VsM.V, d VsM.D, hp (VsM.ru.Plain (VsM.S.heap s) v d), hok (VsM.HeapOk (VsM.S.heap s))]
      (VsM.ru.SlotOk s (Prod.mk v s) d)
      (exact (And.intro hp (And.intro hok (VsM.HeapLe.refl (VsM.S.heap s))))))

    (theorem VsM.ru.box [s VsM.S, u VsM.V, d VsM.D, hu (Eq (VsM.ru.scal u) (Option.some d)), hok (VsM.HeapOk (VsM.S.heap s))]
      (VsM.ru.SlotOk s (match (VsM.alloc s (VsM.B.bbox u)) ((mk l s1) (Prod.mk (VsM.V.vref l) (VsM.hold s1 l)))) d)
      (have ha (And (VsM.HeapOk (VsM.S.heap (VsM.aS (VsM.alloc s (VsM.B.bbox u)))))
                 (And (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap (VsM.aS (VsM.alloc s (VsM.B.bbox u)))))
                      (Eq (VsM.Heap.next (VsM.S.heap (VsM.aS (VsM.alloc s (VsM.B.bbox u)))))
                          (Nat.succ (VsM.aL (VsM.alloc s (VsM.B.bbox u)))))))
        (exact (VsM.ru.alloc s (VsM.B.bbox u) hok)))
      (have hat (Eq (VsM.blkAt (VsM.S.heap (VsM.aS (VsM.alloc s (VsM.B.bbox u)))) (VsM.aL (VsM.alloc s (VsM.B.bbox u))))
                    (Option.some (VsM.B.bbox u)))
        (exact (VsM.alloc_at s (VsM.B.bbox u))))
      (revert ha)
      (generalize (VsM.alloc s (VsM.B.bbox u)) a)
      (intro ha hat)
      (cases a (mk [l s1]
        (cases ha (intro [hok1 hr] (cases hr (intro [hle1 hn1]
          (have hs (VsM.ru.Same (VsM.S.heap s1) (VsM.S.heap (VsM.hold s1 l))) (exact (VsM.ru.Same.hold s1 l)))
          (have hat2 (Eq (VsM.blkAt (VsM.S.heap (VsM.hold s1 l)) l) (Option.some (VsM.B.bbox u)))
            (rw (VsM.ru.Same.blk (VsM.S.heap s1) (VsM.S.heap (VsM.hold s1 l)) hs l))
            (exact hat))
          (constructor)
          (next (exists u) (constructor) (next (exact hat2)) (exact hu))
          (constructor)
          (next (exact (VsM.HeapOk.hold s1 l hok1)))
          (exact (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap (VsM.hold s1 l)) hle1
                   (VsM.ru.Same.le (VsM.S.heap s1) (VsM.S.heap (VsM.hold s1 l)) hs))))))))))

    (theorem VsM.ru.slot [s VsM.S, v VsM.V, d VsM.D, hp (VsM.ru.Plain (VsM.S.heap s) v d), hok (VsM.HeapOk (VsM.S.heap s))]
      (VsM.ru.SlotOk s (VsM.slot s v) d)
      (have hin (VsM.ru.SlotOk s (Prod.mk v s) d) (exact (VsM.ru.inl s v d hp hok)))
      (cases v
        (vlong [i]
          (simp VsM.slot)
          (generalize (VsM.inBox i) bx)
          (cases bx
            (true (exact hin))
            (false (exact (VsM.ru.box s (VsM.V.vlong i) d hp hok)))))
        (vdouble [bits] (exact (VsM.ru.box s (VsM.V.vdouble bits) d hp hok)))
        (vref [l]
          (have hs (VsM.ru.Same (VsM.S.heap s) (VsM.S.heap (VsM.hold s l))) (exact (VsM.ru.Same.hold s l)))
          (exact (And.intro
                   (VsM.ru.Plain.mono (VsM.S.heap s) (VsM.S.heap (VsM.hold s l))
                     (VsM.ru.BoxLe.of_le (VsM.S.heap s) (VsM.S.heap (VsM.hold s l))
                       (VsM.ru.Same.le (VsM.S.heap s) (VsM.S.heap (VsM.hold s l)) hs))
                     (VsM.V.vref l) d hp)
                   (And.intro (VsM.HeapOk.hold s l hok)
                              (VsM.ru.Same.le (VsM.S.heap s) (VsM.S.heap (VsM.hold s l)) hs)))))
        (vkw [y] (exact hin))
        (vsym [y] (exact hin)))
      (all (exact hin)))

    (theorem VsM.ru.slots [vs (List VsM.V)]
      (forall [s VsM.S, xs (List VsM.D)]
        (=> (VsM.ru.PlainL (VsM.S.heap s) vs xs) (VsM.HeapOk (VsM.S.heap s)) (VsM.ru.SlotsOk s (VsM.slots vs s) xs)))
      (induction vs
        (nil (intro s xs hp hok)
          (exact (And.intro hp (And.intro hok (VsM.HeapLe.refl (VsM.S.heap s))))))
        (cons [v t ih] (intro s xs hp hok)
          (cases xs
            (nil (exfalso) (exact hp))
            (cons [d u]
              (cases hp (intro [hv hr]
                (change (VsM.ru.SlotsOk s (VsM.slotsStep (VsM.slot s v) (fun [s1 VsM.S] (VsM.slots t s1))) (List.cons d u)))
                (have h1 (VsM.ru.SlotOk s (VsM.slot s v) d) (exact (VsM.ru.slot s v d hv hok)))
                (revert h1) (generalize (VsM.slot s v) a) (intro h1)
                (cases a (mk [v1 s1]
                  (cases h1 (intro [hp1 hr1] (cases hr1 (intro [hok1 hle1]
                    (simp VsM.slotsStep)
                    (have hr2 (VsM.ru.PlainL (VsM.S.heap s1) t u)
                      (exact (VsM.ru.PlainL.mono (VsM.S.heap s) (VsM.S.heap s1)
                               (VsM.ru.BoxLe.of_le (VsM.S.heap s) (VsM.S.heap s1) hle1) t u hr)))
                    (have h2 (VsM.ru.SlotsOk s1 (VsM.slots t s1) u) (exact (ih s1 u hr2 hok1)))
                    (revert h2) (generalize (VsM.slots t s1) b) (intro h2)
                    (cases b (mk [vs1 s2]
                      (cases h2 (intro [hp2 hr2b] (cases hr2b (intro [hok2 hle2]
                        (have hp1b (VsM.ru.Plain (VsM.S.heap s2) v1 d)
                          (exact (VsM.ru.Plain.mono (VsM.S.heap s1) (VsM.S.heap s2)
                                   (VsM.ru.BoxLe.of_le (VsM.S.heap s1) (VsM.S.heap s2) hle2) v1 d hp1)))
                        (exact (And.intro (And.intro hp1b hp2)
                                          (And.intro hok2 (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap s2)
                                                                            hle1 hle2)))))))))))))))))))))))

    ;; ── a block rewritten in place ─────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.ru.heap_withHeap [s VsM.S, H VsM.Heap] (Eq (VsM.S.heap (VsM.S.withHeap s H)) H)
      (cases s (mk [H0 c tr] (rfl))))
    (theorem VsM.ru.Quiet.withHeap [s VsM.S, H VsM.Heap] (VsM.Quiet s (VsM.S.withHeap s H))
      (cases s (mk [H0 c tr] (rfl))))

    (theorem VsM.ru.setOk_at [H VsM.Heap, l Nat, new VsM.Cell, b0 VsM.B, k Nat, hok (VsM.Fresh H),
                              hb (Eq (VsM.blkAt H l) (Option.some b0)), hk (Eq (Nat.ble (VsM.Heap.next H) k) true)]
      (forall [bq Bool] (=> (Eq (Nat.beq l k) bq) (Eq (VsM.blkAt (VsM.Heap.set H l new) k) (the (Option VsM.B) Option.none))))
      (intro bq hbq)
      (cases bq
        (true
          (have e (Eq l k) (exact (VsM.ru.beq_eq l k hbq)))
          (have hn (Eq (VsM.blkAt H k) (the (Option VsM.B) Option.none)) (exact (hok k hk)))
          (rw (<- e) :at hn) (rw hn :at hb) (discriminate hb))
        (false (rw (VsM.ru.blk_set_other H l new k hbq)) (exact (hok k hk)))))

    (theorem VsM.ru.setBox_at [H VsM.Heap, l Nat, new VsM.Cell, kd Nat, lv Bool, its (List VsM.V), k Nat, u VsM.V,
                               hb (Eq (VsM.blkAt H l) (Option.some (VsM.B.btrans kd lv its))),
                               hk (Eq (VsM.blkAt H k) (Option.some (VsM.B.bbox u)))]
      (forall [bq Bool] (=> (Eq (Nat.beq l k) bq) (Eq (VsM.blkAt (VsM.Heap.set H l new) k) (Option.some (VsM.B.bbox u)))))
      (intro bq hbq)
      (cases bq
        (true
          (have e (Eq l k) (exact (VsM.ru.beq_eq l k hbq)))
          (rw (<- e) :at hk) (rw hk :at hb) (injection hb e2) (discriminate e2))
        (false (rw (VsM.ru.blk_set_other H l new k hbq)) (exact hk))))

    ;; rewriting a builder's block keeps every other block, and so every box
    (theorem VsM.ru.setBlk_ok [s VsM.S, l Nat, b VsM.B, kd Nat, lv Bool, its (List VsM.V),
                               hb (Eq (VsM.blkAt (VsM.S.heap s) l) (Option.some (VsM.B.btrans kd lv its))),
                               hok (VsM.HeapOk (VsM.S.heap s))]
      (And (Eq (VsM.blkAt (VsM.S.heap (VsM.setBlk s l b)) l) (Option.some b))
       (And (VsM.HeapOk (VsM.S.heap (VsM.setBlk s l b)))
        (And (VsM.ru.BoxLe (VsM.S.heap s) (VsM.S.heap (VsM.setBlk s l b))) (VsM.Quiet s (VsM.setBlk s l b)))))
      (have hc (exists [cell VsM.Cell] (And (Eq (VsM.Heap.cell (VsM.S.heap s) l) (Option.some cell))
                                            (Eq (VsM.Cell.blk cell) (VsM.B.btrans kd lv its))))
        (exact (VsM.ru.cell_of_blk (VsM.S.heap s) l (VsM.B.btrans kd lv its) hb)))
      (cases hc (intro [cell hc2] (cases hc2 (intro [hoc hcb]
        (have hsb (Eq (VsM.setBlk s l b) (VsM.S.withHeap s (VsM.Heap.set (VsM.S.heap s) l (VsM.Cell.withBlk cell b))))
          (simp VsM.setBlk) (rw hoc) (try (rfl)))
        (rw hsb)
        (rw (VsM.ru.heap_withHeap s (VsM.Heap.set (VsM.S.heap s) l (VsM.Cell.withBlk cell b))))
        (constructor)
        (next
          (rw (VsM.ru.blk_set_same (VsM.S.heap s) l cell (VsM.Cell.withBlk cell b) hoc))
          (rw (VsM.ru.blk_withBlk cell b)) (try (rfl)))
        (constructor)
        (next
          (have hp2 (And (VsM.FreedZero (VsM.Heap.set (VsM.S.heap s) l (VsM.Cell.withBlk cell b)))
                         (VsM.Flushed (VsM.Heap.set (VsM.S.heap s) l (VsM.Cell.withBlk cell b))))
            (exact (VsM.HeapOk.set_parts (VsM.S.heap s) l cell (VsM.Cell.withBlk cell b) hoc
                     (VsM.FreedZeroAt.withBlk cell b (VsM.HeapOk.fz (VsM.S.heap s) hok l cell hoc))
                     (VsM.QZ.withBlk cell b (VsM.qz_at (VsM.Heap.cells (VsM.S.heap s)) l cell (VsM.HeapOk.fl (VsM.S.heap s) hok)
                                                       hoc))
                     hok)))
          (cases hp2 (intro [hz2 hq2]
            (constructor)
            (next (intro k hk)
              (rw (VsM.ru.next_set (VsM.S.heap s) l (VsM.Cell.withBlk cell b)) :at hk)
              (have hrf (Eq (Nat.beq l k) (Nat.beq l k)) (rfl))
              (exact (VsM.ru.setOk_at (VsM.S.heap s) l (VsM.Cell.withBlk cell b) (VsM.B.btrans kd lv its) k
                                       (VsM.HeapOk.fresh (VsM.S.heap s) hok) hb hk (Nat.beq l k) hrf)))
            (exact (And.intro hz2 hq2)))))
        (constructor)
        (next (intro k u hk)
          (have hrf (Eq (Nat.beq l k) (Nat.beq l k)) (rfl))
          (exact (VsM.ru.setBox_at (VsM.S.heap s) l (VsM.Cell.withBlk cell b) kd lv its k u hb hk (Nat.beq l k) hrf)))
        (exact (VsM.ru.Quiet.withHeap s (VsM.Heap.set (VsM.S.heap s) l (VsM.Cell.withBlk cell b)))))))))

    ;; ── the four ops on plain items ────────────────────────────────────────────────────────────────────────────────────
    (def VsM.ru.vecK [q (Prod (List VsM.V) VsM.S)] VsM.Res (match q ((mk vs1 s1) (VsM.retBlock s1 (VsM.B.bvec vs1)))))

    (theorem VsM.ru.vector [vs (List VsM.V), s VsM.S, xs (List VsM.D),
                            hp (VsM.ru.PlainL (VsM.S.heap s) vs xs), hok (VsM.HeapOk (VsM.S.heap s))]
      (exists [l Nat] (exists [s2 VsM.S] (exists [items (List VsM.V)]
        (And (Eq (VsM.op.vector vs s) (VsM.Res.ok (VsM.V.vref l) s2))
         (And (Eq (VsM.blkAt (VsM.S.heap s2) l) (Option.some (VsM.B.bvec items)))
          (And (VsM.ru.PlainL (VsM.S.heap s2) items xs)
           (And (VsM.HeapOk (VsM.S.heap s2))
            (And (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s2)) (VsM.Quiet s s2)))))))))
      (have hsl (VsM.ru.SlotsOk s (VsM.slots vs s) xs) (exact (VsM.ru.slots vs s xs hp hok)))
      (have hq (VsM.Quiet s (VsM.qS (VsM.slots vs s))) (exact (VsM.Quiet.slots vs s)))
      (have hve (Eq (VsM.op.vector vs s) (VsM.ru.vecK (VsM.slots vs s))) (rfl))
      (revert hsl)
      (generalize (VsM.slots vs s) q)
      (intro hsl hq hve)
      (cases q (mk [vs1 s1]
        (cases hsl (intro [hp1 hr1] (cases hr1 (intro [hok1 hle1]
          (have hr (exists [l Nat] (exists [s2 VsM.S]
                     (And (Eq (VsM.retBlock s1 (VsM.B.bvec vs1)) (VsM.Res.ok (VsM.V.vref l) s2))
                      (And (Eq (VsM.blkAt (VsM.S.heap s2) l) (Option.some (VsM.B.bvec vs1)))
                       (And (VsM.HeapOk (VsM.S.heap s2))
                        (And (VsM.HeapLe (VsM.S.heap s1) (VsM.S.heap s2))
                         (And (Eq (VsM.Heap.next (VsM.S.heap s2)) (Nat.succ l)) (VsM.Quiet s1 s2))))))))
            (exact (VsM.ru.retBlock_at s1 (VsM.B.bvec vs1) hok1)))
          (cases hr (intro [l k1] (cases k1 (intro [s2 k2] (cases k2 (intro [hre k3] (cases k3 (intro [hat k4]
            (cases k4 (intro [hok2 k5] (cases k5 (intro [hle2 k6] (cases k6 (intro [hn hq2]
              (exists l) (exists s2) (exists vs1)
              (constructor) (next (rw hve) (exact hre))
              (constructor) (next (exact hat))
              (constructor) (next (exact (VsM.ru.PlainL.mono (VsM.S.heap s1) (VsM.S.heap s2)
                                           (VsM.ru.BoxLe.of_le (VsM.S.heap s1) (VsM.S.heap s2) hle2) vs1 xs hp1)))
              (constructor) (next (exact hok2))
              (constructor) (next (exact (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s1) (VsM.S.heap s2) hle1 hle2)))
              (exact (VsM.Quiet.trans s s1 s2 hq hq2)))))))))))))))))))))))

    (theorem VsM.ru.transient [l Nat, s VsM.S, items (List VsM.V), xs (List VsM.D),
                               hb (Eq (VsM.blkAt (VsM.S.heap s) l) (Option.some (VsM.B.bvec items))),
                               hp (VsM.ru.PlainL (VsM.S.heap s) items xs), hok (VsM.HeapOk (VsM.S.heap s))]
      (exists [lt Nat] (exists [s3 VsM.S]
        (And (Eq (VsM.op.transient (VsM.V.vref l) s) (VsM.Res.ok (VsM.V.vref lt) s3))
         (And (Eq (VsM.blkAt (VsM.S.heap s3) lt) (Option.some (VsM.B.btrans 0 true items)))
          (And (VsM.ru.PlainL (VsM.S.heap s3) items xs)
           (And (VsM.HeapOk (VsM.S.heap s3))
            (And (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s3)) (VsM.Quiet s s3))))))))
      (have htr (Eq (VsM.op.transient (VsM.V.vref l) s)
                    (VsM.retBlock (VsM.holdAll s (VsM.refsOf items)) (VsM.B.btrans 0 true items)))
        (simp VsM.op.transient) (rw hb) (try (rfl)))
      (have hs (VsM.ru.Same (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))))
        (exact (VsM.ru.Same.fold (VsM.refsOf items) s)))
      (have hqh (VsM.Quiet s (VsM.holdAll s (VsM.refsOf items))) (exact (VsM.ru.Quiet.fold (VsM.refsOf items) s)))
      (have hokh (VsM.HeapOk (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))))
        (exact (VsM.HeapOk.fold (VsM.refsOf items) s hok)))
      (have hr (exists [lt Nat] (exists [s3 VsM.S]
                 (And (Eq (VsM.retBlock (VsM.holdAll s (VsM.refsOf items)) (VsM.B.btrans 0 true items))
                          (VsM.Res.ok (VsM.V.vref lt) s3))
                  (And (Eq (VsM.blkAt (VsM.S.heap s3) lt) (Option.some (VsM.B.btrans 0 true items)))
                   (And (VsM.HeapOk (VsM.S.heap s3))
                    (And (VsM.HeapLe (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) (VsM.S.heap s3))
                     (And (Eq (VsM.Heap.next (VsM.S.heap s3)) (Nat.succ lt))
                          (VsM.Quiet (VsM.holdAll s (VsM.refsOf items)) s3))))))))
        (exact (VsM.ru.retBlock_at (VsM.holdAll s (VsM.refsOf items)) (VsM.B.btrans 0 true items) hokh)))
      (cases hr (intro [lt k1] (cases k1 (intro [s3 k2] (cases k2 (intro [hre k3] (cases k3 (intro [hat k4]
        (cases k4 (intro [hok3 k5] (cases k5 (intro [hle3 k6] (cases k6 (intro [hn hq3]
          (have hle (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s3))
            (exact (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) (VsM.S.heap s3)
                     (VsM.ru.Same.le (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) hs) hle3)))
          (exists lt) (exists s3)
          (constructor) (next (rw htr) (exact hre))
          (constructor) (next (exact hat))
          (constructor) (next (exact (VsM.ru.PlainL.mono (VsM.S.heap s) (VsM.S.heap s3)
                                       (VsM.ru.BoxLe.of_le (VsM.S.heap s) (VsM.S.heap s3) hle) items xs hp)))
          (constructor) (next (exact hok3))
          (constructor) (next (exact hle))
          (exact (VsM.Quiet.trans s (VsM.holdAll s (VsM.refsOf items)) s3 hqh hq3)))))))))))))))))

    (def VsM.ru.conjTK [l Nat, live Bool, items (List VsM.V), q (Prod VsM.V VsM.S)] VsM.Res
      (match q ((mk v1 s1) (VsM.Res.ok (VsM.V.vref l)
                                       (VsM.setBlk s1 l (VsM.B.btrans 0 live (VsM.append items (List.cons v1 List.nil))))))))

    (theorem VsM.ru.conjT [lt Nat, v VsM.V, s VsM.S, items (List VsM.V), xs (List VsM.D), d VsM.D,
                           hb (Eq (VsM.blkAt (VsM.S.heap s) lt) (Option.some (VsM.B.btrans 0 true items))),
                           hp (VsM.ru.PlainL (VsM.S.heap s) items xs), hv (VsM.ru.Plain (VsM.S.heap s) v d),
                           hok (VsM.HeapOk (VsM.S.heap s))]
      (exists [s5 VsM.S] (exists [items5 (List VsM.V)]
        (And (Eq (VsM.op.conjT (VsM.V.vref lt) v s) (VsM.Res.ok (VsM.V.vref lt) s5))
         (And (Eq (VsM.blkAt (VsM.S.heap s5) lt) (Option.some (VsM.B.btrans 0 true items5)))
          (And (VsM.ru.PlainL (VsM.S.heap s5) items5 (VsM.append xs (List.cons d List.nil)))
           (And (VsM.HeapOk (VsM.S.heap s5)) (VsM.Quiet s s5)))))))
      (have hcj (Eq (VsM.op.conjT (VsM.V.vref lt) v s) (VsM.ru.conjTK lt true items (VsM.slot s v)))
        (simp VsM.op.conjT) (rw hb) (try (rfl)))
      (have h1 (VsM.ru.SlotOk s (VsM.slot s v) d) (exact (VsM.ru.slot s v d hv hok)))
      (have hq1 (VsM.Quiet s (VsM.pS (VsM.slot s v))) (exact (VsM.Quiet.slot s v)))
      (revert hcj)
      (generalize (VsM.slot s v) a)
      (intro hcj h1 hq1)
      (cases a (mk [v1 s1]
        (cases h1 (intro [hp1 hr1] (cases hr1 (intro [hok1 hle1]
          (have hb1 (Eq (VsM.blkAt (VsM.S.heap s1) lt) (Option.some (VsM.B.btrans 0 true items)))
            (exact (hle1 lt (VsM.B.btrans 0 true items) hb)))
          (have hpi (VsM.ru.PlainL (VsM.S.heap s1) (VsM.append items (List.cons v1 List.nil))
                                    (VsM.append xs (List.cons d List.nil)))
            (exact (VsM.ru.PlainL.snoc (VsM.S.heap s1) v1 d hp1 items xs
                     (VsM.ru.PlainL.mono (VsM.S.heap s) (VsM.S.heap s1) (VsM.ru.BoxLe.of_le (VsM.S.heap s) (VsM.S.heap s1) hle1)
                                         items xs hp))))
          (have hst (And (Eq (VsM.blkAt (VsM.S.heap (VsM.setBlk s1 lt (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil))))) lt)
                             (Option.some (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil)))))
                     (And (VsM.HeapOk (VsM.S.heap (VsM.setBlk s1 lt (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil))))))
                      (And (VsM.ru.BoxLe (VsM.S.heap s1)
                                         (VsM.S.heap (VsM.setBlk s1 lt (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil))))))
                           (VsM.Quiet s1 (VsM.setBlk s1 lt (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil))))))))
            (exact (VsM.ru.setBlk_ok s1 lt (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil))) 0 true items hb1 hok1)))
          (cases hst (intro [hat k1] (cases k1 (intro [hok5 k2] (cases k2 (intro [hbx hq5]
            (exists (VsM.setBlk s1 lt (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil)))))
            (exists (VsM.append items (List.cons v1 List.nil)))
            (constructor) (next (rw hcj) (try (rfl)))
            (constructor) (next (exact hat))
            (constructor)
            (next (exact (VsM.ru.PlainL.mono (VsM.S.heap s1)
                           (VsM.S.heap (VsM.setBlk s1 lt (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil)))))
                           hbx (VsM.append items (List.cons v1 List.nil)) (VsM.append xs (List.cons d List.nil)) hpi)))
            (constructor) (next (exact hok5))
            (exact (VsM.Quiet.trans s s1 (VsM.setBlk s1 lt (VsM.B.btrans 0 true (VsM.append items (List.cons v1 List.nil))))
                     hq1 hq5)))))))))))))))

    (theorem VsM.ru.persist [lt Nat, s VsM.S, items (List VsM.V), xs (List VsM.D),
                             hb (Eq (VsM.blkAt (VsM.S.heap s) lt) (Option.some (VsM.B.btrans 0 true items))),
                             hp (VsM.ru.PlainL (VsM.S.heap s) items xs), hok (VsM.HeapOk (VsM.S.heap s))]
      (exists [lp Nat] (exists [s6 VsM.S]
        (And (Eq (VsM.op.persistent (VsM.V.vref lt) s) (VsM.Res.ok (VsM.V.vref lp) s6))
         (And (Eq (VsM.observe (VsM.S.heap s6) (VsM.V.vref lp)) (Option.some (VsM.D.dvec (VsM.ru.toDs xs))))
              (VsM.Quiet s s6)))))
      (have hpe (Eq (VsM.op.persistent (VsM.V.vref lt) s) (VsM.retBlock (VsM.holdAll s (VsM.refsOf items)) (VsM.B.bvec items)))
        (simp VsM.op.persistent) (rw hb) (try (rfl)))
      (have hs (VsM.ru.Same (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))))
        (exact (VsM.ru.Same.fold (VsM.refsOf items) s)))
      (have hqh (VsM.Quiet s (VsM.holdAll s (VsM.refsOf items))) (exact (VsM.ru.Quiet.fold (VsM.refsOf items) s)))
      (have hokh (VsM.HeapOk (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))))
        (exact (VsM.HeapOk.fold (VsM.refsOf items) s hok)))
      (have hr (exists [lp Nat] (exists [s6 VsM.S]
                 (And (Eq (VsM.retBlock (VsM.holdAll s (VsM.refsOf items)) (VsM.B.bvec items)) (VsM.Res.ok (VsM.V.vref lp) s6))
                  (And (Eq (VsM.blkAt (VsM.S.heap s6) lp) (Option.some (VsM.B.bvec items)))
                   (And (VsM.HeapOk (VsM.S.heap s6))
                    (And (VsM.HeapLe (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) (VsM.S.heap s6))
                     (And (Eq (VsM.Heap.next (VsM.S.heap s6)) (Nat.succ lp))
                          (VsM.Quiet (VsM.holdAll s (VsM.refsOf items)) s6))))))))
        (exact (VsM.ru.retBlock_at (VsM.holdAll s (VsM.refsOf items)) (VsM.B.bvec items) hokh)))
      (cases hr (intro [lp k1] (cases k1 (intro [s6 k2] (cases k2 (intro [hre k3] (cases k3 (intro [hat k4]
        (cases k4 (intro [hok6 k5] (cases k5 (intro [hle6 k6] (cases k6 (intro [hn hq6]
          (have hle (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s6))
            (exact (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) (VsM.S.heap s6)
                     (VsM.ru.Same.le (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) hs) hle6)))
          (exists lp) (exists s6)
          (constructor) (next (rw hpe) (exact hre))
          (constructor)
          (next (exact (VsM.ru.obs_vec (VsM.S.heap s6) lp items xs lp hat
                         (VsM.ru.PlainL.mono (VsM.S.heap s) (VsM.S.heap s6) (VsM.ru.BoxLe.of_le (VsM.S.heap s) (VsM.S.heap s6) hle)
                                             items xs hp)
                         hn)))
          (exact (VsM.Quiet.trans s (VsM.holdAll s (VsM.refsOf items)) s6 hqh hq6)))))))))))))))))

    (def VsM.ru.conjK [items (List VsM.V), q (Prod VsM.V VsM.S)] VsM.Res
      (match q ((mk v1 s1) (VsM.retBlock s1 (VsM.B.bvec (VsM.append items (List.cons v1 List.nil)))))))

    (theorem VsM.ru.conj [l Nat, v VsM.V, s VsM.S, items (List VsM.V), xs (List VsM.D), d VsM.D,
                          hb (Eq (VsM.blkAt (VsM.S.heap s) l) (Option.some (VsM.B.bvec items))),
                          hp (VsM.ru.PlainL (VsM.S.heap s) items xs), hv (VsM.ru.Plain (VsM.S.heap s) v d),
                          hok (VsM.HeapOk (VsM.S.heap s))]
      (exists [lc Nat] (exists [s5 VsM.S]
        (And (Eq (VsM.op.conj (VsM.V.vref l) v s) (VsM.Res.ok (VsM.V.vref lc) s5))
         (And (Eq (VsM.observe (VsM.S.heap s5) (VsM.V.vref lc))
                  (Option.some (VsM.D.dvec (VsM.ru.toDs (VsM.append xs (List.cons d List.nil))))))
              (VsM.Quiet s s5)))))
      (have hs (VsM.ru.Same (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))))
        (exact (VsM.ru.Same.fold (VsM.refsOf items) s)))
      (have hqh (VsM.Quiet s (VsM.holdAll s (VsM.refsOf items))) (exact (VsM.ru.Quiet.fold (VsM.refsOf items) s)))
      (have hbh (VsM.ru.BoxLe (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))))
        (exact (VsM.ru.BoxLe.of_le (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items)))
                 (VsM.ru.Same.le (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) hs))))
      (have hokh (VsM.HeapOk (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))))
        (exact (VsM.HeapOk.fold (VsM.refsOf items) s hok)))
      (have hph (VsM.ru.PlainL (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) items xs)
        (exact (VsM.ru.PlainL.mono (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) hbh items xs hp)))
      (have hvh (VsM.ru.Plain (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) v d)
        (exact (VsM.ru.Plain.mono (VsM.S.heap s) (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) hbh v d hv)))
      (have hcj (Eq (VsM.op.conj (VsM.V.vref l) v s) (VsM.ru.conjK items (VsM.slot (VsM.holdAll s (VsM.refsOf items)) v)))
        (simp VsM.op.conj) (rw hb) (try (rfl)))
      (have h1 (VsM.ru.SlotOk (VsM.holdAll s (VsM.refsOf items)) (VsM.slot (VsM.holdAll s (VsM.refsOf items)) v) d)
        (exact (VsM.ru.slot (VsM.holdAll s (VsM.refsOf items)) v d hvh hokh)))
      (have hq1 (VsM.Quiet (VsM.holdAll s (VsM.refsOf items)) (VsM.pS (VsM.slot (VsM.holdAll s (VsM.refsOf items)) v)))
        (exact (VsM.Quiet.slot (VsM.holdAll s (VsM.refsOf items)) v)))
      (revert hcj)
      (generalize (VsM.slot (VsM.holdAll s (VsM.refsOf items)) v) a)
      (intro hcj h1 hq1)
      (cases a (mk [v1 s1]
        (cases h1 (intro [hp1 hr1] (cases hr1 (intro [hok1 hle1]
          (have hpi (VsM.ru.PlainL (VsM.S.heap s1) (VsM.append items (List.cons v1 List.nil))
                                    (VsM.append xs (List.cons d List.nil)))
            (exact (VsM.ru.PlainL.snoc (VsM.S.heap s1) v1 d hp1 items xs
                     (VsM.ru.PlainL.mono (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) (VsM.S.heap s1)
                       (VsM.ru.BoxLe.of_le (VsM.S.heap (VsM.holdAll s (VsM.refsOf items))) (VsM.S.heap s1) hle1) items xs hph))))
          (have hr (exists [lc Nat] (exists [s5 VsM.S]
                     (And (Eq (VsM.retBlock s1 (VsM.B.bvec (VsM.append items (List.cons v1 List.nil)))) (VsM.Res.ok (VsM.V.vref lc) s5))
                      (And (Eq (VsM.blkAt (VsM.S.heap s5) lc) (Option.some (VsM.B.bvec (VsM.append items (List.cons v1 List.nil)))))
                       (And (VsM.HeapOk (VsM.S.heap s5))
                        (And (VsM.HeapLe (VsM.S.heap s1) (VsM.S.heap s5))
                         (And (Eq (VsM.Heap.next (VsM.S.heap s5)) (Nat.succ lc)) (VsM.Quiet s1 s5))))))))
            (exact (VsM.ru.retBlock_at s1 (VsM.B.bvec (VsM.append items (List.cons v1 List.nil))) hok1)))
          (cases hr (intro [lc k1] (cases k1 (intro [s5 k2] (cases k2 (intro [hre k3] (cases k3 (intro [hat k4]
            (cases k4 (intro [hok5 k5] (cases k5 (intro [hle5 k6] (cases k6 (intro [hn hq5]
              (exists lc) (exists s5)
              (constructor) (next (rw hcj) (exact hre))
              (constructor)
              (next (exact (VsM.ru.obs_vec (VsM.S.heap s5) lc (VsM.append items (List.cons v1 List.nil))
                             (VsM.append xs (List.cons d List.nil)) lc hat
                             (VsM.ru.PlainL.mono (VsM.S.heap s1) (VsM.S.heap s5) (VsM.ru.BoxLe.of_le (VsM.S.heap s1) (VsM.S.heap s5) hle5)
                                                 (VsM.append items (List.cons v1 List.nil)) (VsM.append xs (List.cons d List.nil)) hpi)
                             hn)))
              (exact (VsM.Quiet.trans s (VsM.holdAll s (VsM.refsOf items)) s5 hqh
                       (VsM.Quiet.trans (VsM.holdAll s (VsM.refsOf items)) s1 s5 hq1 hq5))))))))))))))))))))))))

    ;; ── the two sides, over the arguments' evaluation R at fuel n ──────────────────────────────────────────────────────
    (def VsM.ru.src [es VsM.Es, x VsM.E] VsM.E
      (VsM.E.prim VsM.Op.conj (VsM.Es.econs (VsM.E.prim VsM.Op.vector es) (VsM.Es.econs x VsM.Es.enil))))
    (def VsM.ru.tgt [es VsM.Es, x VsM.E] VsM.E
      (VsM.E.prim VsM.Op.persistent
        (VsM.Es.econs (VsM.E.prim VsM.Op.conjT
                        (VsM.Es.econs (VsM.E.prim VsM.Op.transient (VsM.Es.econs (VsM.E.prim VsM.Op.vector es) VsM.Es.enil))
                                      (VsM.Es.econs x VsM.Es.enil)))
                      VsM.Es.enil)))
    (def VsM.ru.srcF [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), x VsM.E, R VsM.ResL] VsM.Res
      (VsM.ResL.bind
        (VsM.argsStep (VsM.ResL.bind R (fun [vs (List VsM.V), s1 VsM.S]
                                         (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc n) VsM.Op.vector vs
                                                                 (VsM.S.tick s1 VsM.Op.vector)))))
                      (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc (Nat.succ n)) env (VsM.Es.econs x VsM.Es.enil) s1)))
        (fun [vs (List VsM.V), s1 VsM.S]
          (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc (Nat.succ n)) VsM.Op.conj vs (VsM.S.tick s1 VsM.Op.conj))))))
    (def VsM.ru.tgtF [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), x VsM.E, R VsM.ResL] VsM.Res
      (VsM.ResL.bind
        (VsM.argsStep
          (VsM.ResL.bind
            (VsM.argsStep
              (VsM.ResL.bind
                (VsM.argsStep (VsM.ResL.bind R (fun [vs (List VsM.V), s1 VsM.S]
                                                 (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc n) VsM.Op.vector vs
                                                                         (VsM.S.tick s1 VsM.Op.vector)))))
                              (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc (Nat.succ n)) env VsM.Es.enil s1)))
                (fun [vs (List VsM.V), s1 VsM.S]
                  (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc (Nat.succ n)) VsM.Op.transient vs
                                          (VsM.S.tick s1 VsM.Op.transient)))))
              (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc (Nat.succ (Nat.succ n))) env (VsM.Es.econs x VsM.Es.enil) s1)))
            (fun [vs (List VsM.V), s1 VsM.S]
              (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc (Nat.succ (Nat.succ n))) VsM.Op.conjT vs
                                      (VsM.S.tick s1 VsM.Op.conjT)))))
          (fun [s1 VsM.S] (VsM.evArgs (VsM.ev p g h sc (Nat.succ (Nat.succ (Nat.succ n)))) env VsM.Es.enil s1)))
        (fun [vs (List VsM.V), s1 VsM.S]
          (VsM.Res.sink (VsM.prim p (VsM.ev p g h sc (Nat.succ (Nat.succ (Nat.succ n)))) VsM.Op.persistent vs
                                  (VsM.S.tick s1 VsM.Op.persistent))))))

    (theorem VsM.ru.src_eq [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), es VsM.Es, x VsM.E,
                            s VsM.S]
      (Eq (VsM.ev p g h sc (Nat.succ (Nat.succ n)) env (VsM.ru.src es x) s)
          (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es s)))
      (rfl))
    (theorem VsM.ru.tgt_eq [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), es VsM.Es, x VsM.E,
                            s VsM.S]
      (Eq (VsM.ev p g h sc (Nat.succ (Nat.succ (Nat.succ (Nat.succ n)))) env (VsM.ru.tgt es x) s)
          (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es s)))
      (rfl))

    (theorem VsM.ru.srcF_stop [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), x VsM.E, r VsM.Res,
                               hok (Eq (VsM.Res.okB r) false)]
      (Eq (VsM.ru.srcF p g h sc n env x (VsM.ResL.stop r)) r)
      (cases r (ok [v s] (discriminate hok)))
      (all (rfl)))
    (theorem VsM.ru.tgtF_stop [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), x VsM.E, r VsM.Res,
                               hok (Eq (VsM.Res.okB r) false)]
      (Eq (VsM.ru.tgtF p g h sc n env x (VsM.ResL.stop r)) r)
      (cases r (ok [v s] (discriminate hok)))
      (all (rfl)))

    ;; the source answers the conj'd vector's data, with no host call
    (theorem VsM.ru.srcF_ok [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), x VsM.E, vx VsM.V,
                             d VsM.D, vs (List VsM.V), s1 VsM.S, xs (List VsM.D),
                             hxv (forall [m Nat, s VsM.S] (Eq (VsM.ev p g h sc (Nat.succ m) env x s) (VsM.Res.ok vx s))),
                             hpx (VsM.ru.Plain (VsM.S.heap s1) vx d),
                             hp (VsM.ru.PlainL (VsM.S.heap s1) vs xs), hok (VsM.HeapOk (VsM.S.heap s1))]
      (exists [v VsM.V] (exists [s5 VsM.S]
        (And (Eq (VsM.ru.srcF p g h sc n env x (VsM.ResL.ok vs s1)) (VsM.Res.ok v s5))
         (And (Eq (VsM.observe (VsM.S.heap s5) v) (Option.some (VsM.D.dvec (VsM.ru.toDs (VsM.append xs (List.cons d List.nil))))))
              (VsM.Quiet s1 s5)))))
      (have hp0 (VsM.ru.PlainL (VsM.S.heap (VsM.S.tick s1 VsM.Op.vector)) vs xs) (rw (VsM.heap_tick s1 VsM.Op.vector)) (exact hp))
      (have hok0 (VsM.HeapOk (VsM.S.heap (VsM.S.tick s1 VsM.Op.vector))) (rw (VsM.heap_tick s1 VsM.Op.vector)) (exact hok))
      (have hv0 (exists [l Nat] (exists [s2 VsM.S] (exists [items (List VsM.V)]
                  (And (Eq (VsM.op.vector vs (VsM.S.tick s1 VsM.Op.vector)) (VsM.Res.ok (VsM.V.vref l) s2))
                   (And (Eq (VsM.blkAt (VsM.S.heap s2) l) (Option.some (VsM.B.bvec items)))
                    (And (VsM.ru.PlainL (VsM.S.heap s2) items xs)
                     (And (VsM.HeapOk (VsM.S.heap s2))
                      (And (VsM.HeapLe (VsM.S.heap (VsM.S.tick s1 VsM.Op.vector)) (VsM.S.heap s2))
                           (VsM.Quiet (VsM.S.tick s1 VsM.Op.vector) s2)))))))))
        (exact (VsM.ru.vector vs (VsM.S.tick s1 VsM.Op.vector) xs hp0 hok0)))
      (cases hv0 (intro [l k1] (cases k1 (intro [s2 k2] (cases k2 (intro [items k3] (cases k3 (intro [hvec k4]
        (cases k4 (intro [hb k5] (cases k5 (intro [hpi k6] (cases k6 (intro [hok2 k7] (cases k7 (intro [hle2 hq2]
          (rw (VsM.heap_tick s1 VsM.Op.vector) :at hle2)
          (have hb3 (Eq (VsM.blkAt (VsM.S.heap (VsM.S.tick s2 VsM.Op.conj)) l) (Option.some (VsM.B.bvec items)))
            (rw (VsM.heap_tick s2 VsM.Op.conj)) (exact hb))
          (have hp3 (VsM.ru.PlainL (VsM.S.heap (VsM.S.tick s2 VsM.Op.conj)) items xs) (rw (VsM.heap_tick s2 VsM.Op.conj)) (exact hpi))
          (have hx3 (VsM.ru.Plain (VsM.S.heap (VsM.S.tick s2 VsM.Op.conj)) vx d)
            (rw (VsM.heap_tick s2 VsM.Op.conj))
            (exact (VsM.ru.Plain.mono (VsM.S.heap s1) (VsM.S.heap s2) (VsM.ru.BoxLe.of_le (VsM.S.heap s1) (VsM.S.heap s2) hle2)
                                      vx d hpx)))
          (have hok3 (VsM.HeapOk (VsM.S.heap (VsM.S.tick s2 VsM.Op.conj))) (rw (VsM.heap_tick s2 VsM.Op.conj)) (exact hok2))
          (have hc0 (exists [lc Nat] (exists [s5 VsM.S]
                      (And (Eq (VsM.op.conj (VsM.V.vref l) vx (VsM.S.tick s2 VsM.Op.conj)) (VsM.Res.ok (VsM.V.vref lc) s5))
                       (And (Eq (VsM.observe (VsM.S.heap s5) (VsM.V.vref lc))
                                (Option.some (VsM.D.dvec (VsM.ru.toDs (VsM.append xs (List.cons d List.nil))))))
                            (VsM.Quiet (VsM.S.tick s2 VsM.Op.conj) s5)))))
            (exact (VsM.ru.conj l vx (VsM.S.tick s2 VsM.Op.conj) items xs d hb3 hp3 hx3 hok3)))
          (cases hc0 (intro [lc j1] (cases j1 (intro [s5 j2] (cases j2 (intro [hc j3] (cases j3 (intro [hobs hq5]
            (exists (VsM.V.vref lc)) (exists s5)
            (constructor)
            (next (simp VsM.ru.srcF VsM.ResL.bind VsM.argsStep VsM.evArgs VsM.prim VsM.args2) (rw hvec) (rw (VsM.Res.sink_ref l s2))
                  (simp VsM.ResL.bind VsM.argsStep VsM.evArgs VsM.prim VsM.args2) (rw (hxv n s2))
                  (simp VsM.ResL.bind VsM.argsStep VsM.evArgs VsM.prim VsM.args2) (rw hc) (try (rfl)))
            (constructor)
            (next (exact hobs))
            (exact (VsM.Quiet.trans s1 s2 s5 (VsM.ru.Qt s1 s2 VsM.Op.vector hq2) (VsM.ru.Qt s2 s5 VsM.Op.conj hq5))))))))))))))))))))))))))))

    ;; the target answers the same data, with no host call
    (theorem VsM.ru.tgtF_ok [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), x VsM.E, vx VsM.V,
                             d VsM.D, vs (List VsM.V), s1 VsM.S, xs (List VsM.D),
                             hxv (forall [m Nat, s VsM.S] (Eq (VsM.ev p g h sc (Nat.succ m) env x s) (VsM.Res.ok vx s))),
                             hpx (VsM.ru.Plain (VsM.S.heap s1) vx d),
                             hp (VsM.ru.PlainL (VsM.S.heap s1) vs xs), hok (VsM.HeapOk (VsM.S.heap s1))]
      (exists [v VsM.V] (exists [s6 VsM.S]
        (And (Eq (VsM.ru.tgtF p g h sc n env x (VsM.ResL.ok vs s1)) (VsM.Res.ok v s6))
         (And (Eq (VsM.observe (VsM.S.heap s6) v) (Option.some (VsM.D.dvec (VsM.ru.toDs (VsM.append xs (List.cons d List.nil))))))
              (VsM.Quiet s1 s6)))))
      (have hp0 (VsM.ru.PlainL (VsM.S.heap (VsM.S.tick s1 VsM.Op.vector)) vs xs) (rw (VsM.heap_tick s1 VsM.Op.vector)) (exact hp))
      (have hok0 (VsM.HeapOk (VsM.S.heap (VsM.S.tick s1 VsM.Op.vector))) (rw (VsM.heap_tick s1 VsM.Op.vector)) (exact hok))
      (have hv0 (exists [l Nat] (exists [s2 VsM.S] (exists [items (List VsM.V)]
                  (And (Eq (VsM.op.vector vs (VsM.S.tick s1 VsM.Op.vector)) (VsM.Res.ok (VsM.V.vref l) s2))
                   (And (Eq (VsM.blkAt (VsM.S.heap s2) l) (Option.some (VsM.B.bvec items)))
                    (And (VsM.ru.PlainL (VsM.S.heap s2) items xs)
                     (And (VsM.HeapOk (VsM.S.heap s2))
                      (And (VsM.HeapLe (VsM.S.heap (VsM.S.tick s1 VsM.Op.vector)) (VsM.S.heap s2))
                           (VsM.Quiet (VsM.S.tick s1 VsM.Op.vector) s2)))))))))
        (exact (VsM.ru.vector vs (VsM.S.tick s1 VsM.Op.vector) xs hp0 hok0)))
      (cases hv0 (intro [l k1] (cases k1 (intro [s2 k2] (cases k2 (intro [items k3] (cases k3 (intro [hvec k4]
        (cases k4 (intro [hb k5] (cases k5 (intro [hpi k6] (cases k6 (intro [hok2 k7] (cases k7 (intro [hle2 hq2]
          (rw (VsM.heap_tick s1 VsM.Op.vector) :at hle2)
          ;; transient
          (have hbt0 (Eq (VsM.blkAt (VsM.S.heap (VsM.S.tick s2 VsM.Op.transient)) l) (Option.some (VsM.B.bvec items)))
            (rw (VsM.heap_tick s2 VsM.Op.transient)) (exact hb))
          (have hpt0 (VsM.ru.PlainL (VsM.S.heap (VsM.S.tick s2 VsM.Op.transient)) items xs)
            (rw (VsM.heap_tick s2 VsM.Op.transient)) (exact hpi))
          (have hokt0 (VsM.HeapOk (VsM.S.heap (VsM.S.tick s2 VsM.Op.transient))) (rw (VsM.heap_tick s2 VsM.Op.transient)) (exact hok2))
          (have ht0 (exists [lt Nat] (exists [s3 VsM.S]
                      (And (Eq (VsM.op.transient (VsM.V.vref l) (VsM.S.tick s2 VsM.Op.transient)) (VsM.Res.ok (VsM.V.vref lt) s3))
                       (And (Eq (VsM.blkAt (VsM.S.heap s3) lt) (Option.some (VsM.B.btrans 0 true items)))
                        (And (VsM.ru.PlainL (VsM.S.heap s3) items xs)
                         (And (VsM.HeapOk (VsM.S.heap s3))
                          (And (VsM.HeapLe (VsM.S.heap (VsM.S.tick s2 VsM.Op.transient)) (VsM.S.heap s3))
                               (VsM.Quiet (VsM.S.tick s2 VsM.Op.transient) s3))))))))
            (exact (VsM.ru.transient l (VsM.S.tick s2 VsM.Op.transient) items xs hbt0 hpt0 hokt0)))
          (cases ht0 (intro [lt j1] (cases j1 (intro [s3 j2] (cases j2 (intro [htr j3] (cases j3 (intro [hbt j4]
            (cases j4 (intro [hpt j5] (cases j5 (intro [hok3 j6] (cases j6 (intro [hle3 hq3]
              (rw (VsM.heap_tick s2 VsM.Op.transient) :at hle3)
              ;; conj!
              (have hb4 (Eq (VsM.blkAt (VsM.S.heap (VsM.S.tick s3 VsM.Op.conjT)) lt) (Option.some (VsM.B.btrans 0 true items)))
                (rw (VsM.heap_tick s3 VsM.Op.conjT)) (exact hbt))
              (have hp4 (VsM.ru.PlainL (VsM.S.heap (VsM.S.tick s3 VsM.Op.conjT)) items xs)
                (rw (VsM.heap_tick s3 VsM.Op.conjT)) (exact hpt))
              (have hx4 (VsM.ru.Plain (VsM.S.heap (VsM.S.tick s3 VsM.Op.conjT)) vx d)
                (rw (VsM.heap_tick s3 VsM.Op.conjT))
                (exact (VsM.ru.Plain.mono (VsM.S.heap s1) (VsM.S.heap s3)
                         (VsM.ru.BoxLe.of_le (VsM.S.heap s1) (VsM.S.heap s3)
                           (VsM.HeapLe.trans (VsM.S.heap s1) (VsM.S.heap s2) (VsM.S.heap s3) hle2 hle3))
                         vx d hpx)))
              (have hok4 (VsM.HeapOk (VsM.S.heap (VsM.S.tick s3 VsM.Op.conjT))) (rw (VsM.heap_tick s3 VsM.Op.conjT)) (exact hok3))
              (have hc0 (exists [s5 VsM.S] (exists [items5 (List VsM.V)]
                          (And (Eq (VsM.op.conjT (VsM.V.vref lt) vx (VsM.S.tick s3 VsM.Op.conjT)) (VsM.Res.ok (VsM.V.vref lt) s5))
                           (And (Eq (VsM.blkAt (VsM.S.heap s5) lt) (Option.some (VsM.B.btrans 0 true items5)))
                            (And (VsM.ru.PlainL (VsM.S.heap s5) items5 (VsM.append xs (List.cons d List.nil)))
                             (And (VsM.HeapOk (VsM.S.heap s5)) (VsM.Quiet (VsM.S.tick s3 VsM.Op.conjT) s5)))))))
                (exact (VsM.ru.conjT lt vx (VsM.S.tick s3 VsM.Op.conjT) items xs d hb4 hp4 hx4 hok4)))
              (cases hc0 (intro [s5 i1] (cases i1 (intro [items5 i2] (cases i2 (intro [hcj i3] (cases i3 (intro [hb5 i4]
                (cases i4 (intro [hp5 i5] (cases i5 (intro [hok5 hq5]
                  ;; persistent!
                  (have hb6 (Eq (VsM.blkAt (VsM.S.heap (VsM.S.tick s5 VsM.Op.persistent)) lt)
                                (Option.some (VsM.B.btrans 0 true items5)))
                    (rw (VsM.heap_tick s5 VsM.Op.persistent)) (exact hb5))
                  (have hp6 (VsM.ru.PlainL (VsM.S.heap (VsM.S.tick s5 VsM.Op.persistent)) items5 (VsM.append xs (List.cons d List.nil)))
                    (rw (VsM.heap_tick s5 VsM.Op.persistent)) (exact hp5))
                  (have hok6 (VsM.HeapOk (VsM.S.heap (VsM.S.tick s5 VsM.Op.persistent)))
                    (rw (VsM.heap_tick s5 VsM.Op.persistent)) (exact hok5))
                  (have hpe0 (exists [lp Nat] (exists [s6 VsM.S]
                               (And (Eq (VsM.op.persistent (VsM.V.vref lt) (VsM.S.tick s5 VsM.Op.persistent))
                                        (VsM.Res.ok (VsM.V.vref lp) s6))
                                (And (Eq (VsM.observe (VsM.S.heap s6) (VsM.V.vref lp))
                                         (Option.some (VsM.D.dvec (VsM.ru.toDs (VsM.append xs (List.cons d List.nil))))))
                                     (VsM.Quiet (VsM.S.tick s5 VsM.Op.persistent) s6)))))
                    (exact (VsM.ru.persist lt (VsM.S.tick s5 VsM.Op.persistent) items5 (VsM.append xs (List.cons d List.nil))
                                           hb6 hp6 hok6)))
                  (cases hpe0 (intro [lp m1] (cases m1 (intro [s6 m2] (cases m2 (intro [hpe m3] (cases m3 (intro [hobs hq6]
                    (exists (VsM.V.vref lp)) (exists s6)
                    (constructor)
                    (next (simp VsM.ru.tgtF VsM.ResL.bind VsM.argsStep VsM.evArgs VsM.prim VsM.args1 VsM.args2) (rw hvec) (rw (VsM.Res.sink_ref l s2))
                          (simp VsM.ResL.bind VsM.argsStep VsM.evArgs VsM.prim VsM.args1 VsM.args2) (rw htr) (rw (VsM.Res.sink_ref lt s3))
                          (simp VsM.ResL.bind VsM.argsStep VsM.evArgs VsM.prim VsM.args1 VsM.args2) (rw (hxv (Nat.succ n) s3))
                          (simp VsM.ResL.bind VsM.argsStep VsM.evArgs VsM.prim VsM.args1 VsM.args2) (rw hcj) (rw (VsM.Res.sink_ref lt s5))
                          (simp VsM.ResL.bind VsM.argsStep VsM.evArgs VsM.prim VsM.args1 VsM.args2) (rw hpe) (try (rfl)))
                    (constructor)
                    (next (exact hobs))
                    (exact (VsM.Quiet.trans s1 s2 s6 (VsM.ru.Qt s1 s2 VsM.Op.vector hq2)
                             (VsM.Quiet.trans s2 s3 s6 (VsM.ru.Qt s2 s3 VsM.Op.transient hq3)
                               (VsM.Quiet.trans s3 s5 s6 (VsM.ru.Qt s3 s5 VsM.Op.conjT hq5)
                                                (VsM.ru.Qt s5 s6 VsM.Op.persistent hq6))))))))))))))))))))))))))))))))))))))))))))))))))))))))

    ;; ── both sides at once ─────────────────────────────────────────────────────────────────────────────────────────────
    (def VsM.ru.outOf [v VsM.V, s VsM.S] VsM.Out
      (VsM.Out.mk (VsM.R.ok v) (VsM.S.heap s) (VsM.S.cost s) (VsM.rev (VsM.S.trace s))))
    ;; the sides agree: both answer a value with the same observation, or both answer the same result, never recur or stuck
    (def VsM.ru.Rel [a VsM.Res, b VsM.Res] Prop
      (match a
        ((ok vS sS) (match b ((ok vT sT) (Eq (VsM.Out.obs (VsM.ru.outOf vS sS)) (VsM.Out.obs (VsM.ru.outOf vT sT)))) (_ False)))
        ((recur vs s) False)
        ((stuck cls s) False)
        (_ (Eq a b))))

    (theorem VsM.ru.okPair [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), x VsM.E, vx VsM.V,
                            d VsM.D, vs (List VsM.V), s1 VsM.S, xs (List VsM.D),
                            hxv (forall [m Nat, s VsM.S] (Eq (VsM.ev p g h sc (Nat.succ m) env x s) (VsM.Res.ok vx s))),
                            hpx (VsM.ru.Plain (VsM.S.heap s1) vx d),
                            hp (VsM.ru.PlainL (VsM.S.heap s1) vs xs), hok (VsM.HeapOk (VsM.S.heap s1))]
      (VsM.ru.Rel (VsM.ru.srcF p g h sc n env x (VsM.ResL.ok vs s1)) (VsM.ru.tgtF p g h sc n env x (VsM.ResL.ok vs s1)))
      (have hs (exists [v VsM.V] (exists [s5 VsM.S]
                 (And (Eq (VsM.ru.srcF p g h sc n env x (VsM.ResL.ok vs s1)) (VsM.Res.ok v s5))
                  (And (Eq (VsM.observe (VsM.S.heap s5) v) (Option.some (VsM.D.dvec (VsM.ru.toDs (VsM.append xs (List.cons d List.nil))))))
                       (VsM.Quiet s1 s5)))))
        (exact (VsM.ru.srcF_ok p g h sc n env x vx d vs s1 xs hxv hpx hp hok)))
      (have ht (exists [v VsM.V] (exists [s6 VsM.S]
                 (And (Eq (VsM.ru.tgtF p g h sc n env x (VsM.ResL.ok vs s1)) (VsM.Res.ok v s6))
                  (And (Eq (VsM.observe (VsM.S.heap s6) v) (Option.some (VsM.D.dvec (VsM.ru.toDs (VsM.append xs (List.cons d List.nil))))))
                       (VsM.Quiet s1 s6)))))
        (exact (VsM.ru.tgtF_ok p g h sc n env x vx d vs s1 xs hxv hpx hp hok)))
      (cases hs (intro [vS k1] (cases k1 (intro [sS k2] (cases k2 (intro [hS k3] (cases k3 (intro [hoS hqS]
        (cases ht (intro [vT j1] (cases j1 (intro [sT j2] (cases j2 (intro [hT j3] (cases j3 (intro [hoT hqT]
          (rw hS) (rw hT)
          (simp VsM.ru.Rel VsM.Out.obs VsM.R.isOk VsM.R.val VsM.Out.r VsM.Out.heap VsM.Out.trace VsM.ru.outOf)
          (rw hoS) (rw hoT) (rw (VsM.Quiet.rev s1 sS hqS)) (rw (VsM.Quiet.rev s1 sT hqT)) (try (rfl)))))))))))))))))))

    (theorem VsM.ru.core [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), x VsM.E, vx VsM.V,
                          d VsM.D, H VsM.Heap,
                          hxv (forall [m Nat, s VsM.S] (Eq (VsM.ev p g h sc (Nat.succ m) env x s) (VsM.Res.ok vx s))),
                          hpd (VsM.ru.Plain H vx d), R VsM.ResL,
                          hstop (forall [r VsM.Res] (=> (Eq R (VsM.ResL.stop r)) (Eq (VsM.Res.okB r) false))),
                          hsane (Eq (VsM.ResL.sane R) true),
                          hargs (forall [vs (List VsM.V), s1 VsM.S]
                                  (=> (Eq R (VsM.ResL.ok vs s1))
                                      (exists [xs (List VsM.D)]
                                        (And (VsM.ru.PlainL (VsM.S.heap s1) vs xs)
                                             (And (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe H (VsM.S.heap s1)))))))]
      (VsM.ru.Rel (VsM.ru.srcF p g h sc n env x R) (VsM.ru.tgtF p g h sc n env x R))
      (cases R
        (ok [vs s1]
          (have hrefl (Eq (VsM.ResL.ok vs s1) (VsM.ResL.ok vs s1)) (rfl))
          (have ha (exists [xs (List VsM.D)]
                     (And (VsM.ru.PlainL (VsM.S.heap s1) vs xs) (And (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe H (VsM.S.heap s1)))))
            (exact (hargs vs s1 hrefl)))
          (cases ha (intro [xs k1] (cases k1 (intro [hpl k2] (cases k2 (intro [hok1 hle1]
            (exact (VsM.ru.okPair p g h sc n env x vx d vs s1 xs hxv
                     (VsM.ru.Plain.mono H (VsM.S.heap s1) (VsM.ru.BoxLe.of_le H (VsM.S.heap s1) hle1) vx d hpd)
                     hpl hok1)))))))))
        (stop [r1]
          (have hok (Eq (VsM.Res.okB r1) false)
            (have hrefl (Eq (VsM.ResL.stop r1) (VsM.ResL.stop r1)) (rfl))
            (exact (hstop r1 hrefl)))
          (rw (VsM.ru.srcF_stop p g h sc n env x r1 hok))
          (rw (VsM.ru.tgtF_stop p g h sc n env x r1 hok))
          (cases r1
            (ok [v s] (discriminate hok))
            (recur [vs s] (discriminate hsane))
            (stuck [c s] (discriminate hsane)))
          (all (rfl)))))

    ;; ── the arguments: scalar-typed, so each answers a plain value ─────────────────────────────────────────────────────
    (theorem VsM.ru.args [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, hp (VsM.ProgOk p), n Nat, G VsM.Ctx,
                          env (List VsM.V), es VsM.Es]
      (forall [s VsM.S, vs (List VsM.V), s1 VsM.S]
        (=> (VsM.AllScalar p G es) (VsM.EnvTy (VsM.S.heap s) env G) (VsM.HeapOk (VsM.S.heap s))
            (Eq (VsM.evArgs (VsM.ev p g h sc n) env es s) (VsM.ResL.ok vs s1))
            (exists [xs (List VsM.D)] (And (VsM.ru.PlainL (VsM.S.heap s1) vs xs)
                                           (And (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe (VsM.S.heap s) (VsM.S.heap s1)))))))
      (induction es
        (enil (intro s vs s1 hs he hh heq)
          (injection heq e1 e2)
          (rw (<- e1)) (rw (<- e2))
          (exists (the (List VsM.D) List.nil))
          (exact (And.intro True.intro (And.intro hh (VsM.HeapLe.refl (VsM.S.heap s))))))
        (econs [e rest ihe ihr]
          (intro s vs s1 hs he hh heq)
          (cases hs (intro [hx hrest]
            (cases hx (intro [t hx2] (cases hx2 (intro [r hx3] (cases hx3 (intro [hsc het]
              (have hpost (VsM.Post t r (VsM.S.heap s) (VsM.ev p g h sc n env e s))
                (exact (VsM.sound_ev p g h sc hp n G e t r env s het he hh)))
              (have h2 (Eq (VsM.argsStep (VsM.ev p g h sc n env e s) (fun [s2 VsM.S] (VsM.evArgs (VsM.ev p g h sc n) env rest s2)))
                           (VsM.ResL.ok vs s1))
                (exact heq))
              (clear heq)
              (revert hpost)
              (generalize (VsM.ev p g h sc n env e s) q)
              (intro hpost h2)
              (cases q
                (ok [v s2]
                  (simp VsM.argsStep :at h2)
                  (revert h2)
                  (generalize (VsM.evArgs (VsM.ev p g h sc n) env rest s2) q2 :eq hq2)
                  (intro h2)
                  (cases q2
                    (ok [vs2 s3]
                      (injection h2 e1 e2)
                      (cases hpost (intro [hv hpr] (cases hpr (intro [hok2 hle2]
                        (have hd (exists [d VsM.D] (VsM.ru.Plain (VsM.S.heap s2) v d))
                          (exact (VsM.ru.scalar_plain (VsM.S.heap s2) v t hv hsc)))
                        (have hr (exists [xs (List VsM.D)] (And (VsM.ru.PlainL (VsM.S.heap s3) vs2 xs)
                                                                (And (VsM.HeapOk (VsM.S.heap s3)) (VsM.HeapLe (VsM.S.heap s2) (VsM.S.heap s3)))))
                          (exact (ihr s2 vs2 s3 hrest (VsM.EnvTy.mono (VsM.S.heap s) (VsM.S.heap s2) hle2 env G he) hok2 hq2)))
                        (rw (<- e1)) (rw (<- e2))
                        (cases hd (intro [d hpd] (cases hr (intro [xs k1] (cases k1 (intro [hpx k2] (cases k2 (intro [hok3 hle3]
                          (exists (List.cons d xs))
                          (exact (And.intro
                                   (And.intro (VsM.ru.Plain.mono (VsM.S.heap s2) (VsM.S.heap s3)
                                                (VsM.ru.BoxLe.of_le (VsM.S.heap s2) (VsM.S.heap s3) hle3) v d hpd)
                                              hpx)
                                   (And.intro hok3 (VsM.HeapLe.trans (VsM.S.heap s) (VsM.S.heap s2) (VsM.S.heap s3) hle2 hle3)))))))))))))))))
                    (stop [r1] (discriminate h2)))))
              (all (discriminate h2)))))))))))))

    (theorem VsM.ru.allTyped [p VsM.Prog, G VsM.Ctx, es VsM.Es] (=> (VsM.AllScalar p G es) (VsM.AllTyped p G es))
      (induction es
        (enil (intro hs) (exact True.intro))
        (econs [e rest ihe ihr] (intro hs)
          (cases hs (intro [hx hrest]
            (cases hx (intro [t hx2] (cases hx2 (intro [r hx3] (cases hx3 (intro [hsc het]
              (constructor)
              (next (exists t) (exists r) (exact het))
              (exact (ihr hrest)))))))))))))

    ;; ── x: a literal or a local, so at any fuel it answers one value and touches nothing ───────────────────────────────
    (def VsM.ru.locR [o (Option VsM.V), s VsM.S] VsM.Res
      (match o (none (VsM.Res.stuck "unbound-local" s)) ((some v) (VsM.Res.ok v s))))

    (theorem VsM.ru.leafEv [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, hp (VsM.ProgOk p), G VsM.Ctx, x VsM.E,
                            t VsM.Ty, r VsM.Row, env (List VsM.V), H VsM.Heap,
                            hl (VsM.Leaf x), hx (VsM.HasType p G x t r), he (VsM.EnvTy H env G), hh (VsM.HeapOk H)]
      (exists [vx VsM.V] (And (forall [m Nat, s VsM.S] (Eq (VsM.ev p g h sc (Nat.succ m) env x s) (VsM.Res.ok vx s)))
                              (VsM.ValTy H vx t)))
      (cases hl
        (lit [v]
          (have hpost (VsM.Post t r H (VsM.Res.ok v (VsM.S.mk H VsM.Cost.zero List.nil)))
            (exact (VsM.sound_ev p g h sc hp (Nat.succ Nat.zero) G (VsM.E.lit v) t r env (VsM.S.mk H VsM.Cost.zero List.nil)
                                 hx he hh)))
          (exists v) (constructor)
          (next (intro m s) (rfl))
          (cases hpost (intro [hv hr] (exact hv))))
        (loc [i]
          (have hpost (VsM.Post t r H (VsM.ru.locR (VsM.nth env i) (VsM.S.mk H VsM.Cost.zero List.nil)))
            (exact (VsM.sound_ev p g h sc hp (Nat.succ Nat.zero) G (VsM.E.loc i) t r env (VsM.S.mk H VsM.Cost.zero List.nil)
                                 hx he hh)))
          (change (exists [vx VsM.V] (And (forall [m Nat, s VsM.S] (Eq (VsM.ru.locR (VsM.nth env i) s) (VsM.Res.ok vx s)))
                                          (VsM.ValTy H vx t))))
          (revert hpost)
          (generalize (VsM.nth env i) oi)
          (intro hpost)
          (cases oi
            (none (exfalso) (exact hpost))
            (some [v] (exists v) (constructor) (next (intro m s) (rfl)) (cases hpost (intro [hv hr] (exact hv))))))))

    ;; ── the rule keeps the program's meaning ───────────────────────────────────────────────────────────────────────────
    (theorem VsM.ru.sound [p VsM.Prog, G VsM.Ctx, es VsM.Es, x VsM.E, t VsM.Ty, r VsM.Row, hp (VsM.ProgOk p),
                           hs (VsM.AllScalar p G es), hl (VsM.Leaf x), hx (VsM.HasType p G x t r),
                           ht (Eq (VsM.Ty.scalar t) true)]
      (VsM.Equiv p G (VsM.ru.src es x) (VsM.ru.tgt es x))
      (intro g h sc env H he hh)
      (have hlv (exists [vx VsM.V] (And (forall [m Nat, s VsM.S] (Eq (VsM.ev p g h sc (Nat.succ m) env x s) (VsM.Res.ok vx s)))
                                        (VsM.ValTy H vx t)))
        (exact (VsM.ru.leafEv p g h sc hp G x t r env H hl hx he hh)))
      (cases hlv (intro [vx k1] (cases k1 (intro [hxv hvt]
        (have hdx (exists [d VsM.D] (VsM.ru.Plain H vx d)) (exact (VsM.ru.scalar_plain H vx t hvt ht)))
        (cases hdx (intro [d hpd]
          (have hcore (forall [n Nat]
                        (VsM.ru.Rel (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)))
                                    (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)))))
            (intro n)
            (have hstop (forall [r1 VsM.Res]
                          (=> (Eq (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) (VsM.ResL.stop r1))
                              (Eq (VsM.Res.okB r1) false)))
              (intro r1 hr1)
              (exact (VsM.evArgs_stop_notok (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil) r1 hr1)))
            (have hsane (Eq (VsM.ResL.sane (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) true)
              (exact (VsM.typed_sane p g h sc hp n G env es (VsM.S.mk H VsM.Cost.zero List.nil) (VsM.ru.allTyped p G es hs) he hh)))
            (have hargs (forall [vs (List VsM.V), s1 VsM.S]
                          (=> (Eq (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) (VsM.ResL.ok vs s1))
                              (exists [xs (List VsM.D)]
                                (And (VsM.ru.PlainL (VsM.S.heap s1) vs xs) (And (VsM.HeapOk (VsM.S.heap s1)) (VsM.HeapLe H (VsM.S.heap s1)))))))
              (intro vs s1 hr1)
              (exact (VsM.ru.args p g h sc hp n G env es (VsM.S.mk H VsM.Cost.zero List.nil) vs s1 hs he hh hr1)))
            (exact (VsM.ru.core p g h sc n env x vx d H hxv hpd
                     (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)) hstop hsane hargs)))
          (constructor)
          ;; an answer of the source is the target's
          (next
            (intro N o heq)
            (simp VsM.eval :at heq)
            (cases N
              (zero (discriminate heq))
              (succ [N1]
                (cases N1
                  (zero (discriminate heq))
                  (succ [n]
                    (rw (VsM.ru.src_eq p g h sc n env es x (VsM.S.mk H VsM.Cost.zero List.nil)) :at heq)
                    (have hc (VsM.ru.Rel (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)))
                                         (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))))
                      (exact (hcore n)))
                    (have htg (Eq (VsM.ev p g h sc (Nat.succ (Nat.succ (Nat.succ (Nat.succ n)))) env (VsM.ru.tgt es x)
                                          (VsM.S.mk H VsM.Cost.zero List.nil))
                                  (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))))
                      (exact (VsM.ru.tgt_eq p g h sc n env es x (VsM.S.mk H VsM.Cost.zero List.nil))))
                    (revert heq)
                    (generalize (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) B)
                    (generalize (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) A)
                    (intro heq hc htg)
                    (cases A
                      (ok [vS sS]
                        (cases B
                          (ok [vT sT]
                            (simp VsM.Res.toAns :at heq) (injection heq ho) (rw (<- ho))
                            (exists (Nat.succ (Nat.succ (Nat.succ (Nat.succ n))))) (exists (VsM.ru.outOf vT sT))
                            (constructor)
                            (next (simp VsM.eval) (rw htg) (try (rfl)))
                            (next (exact hc))))
                        (all (exfalso) (exact hc)))
                      (recur [vs s] (exfalso) (exact hc))
                      (stuck [c s] (exfalso) (exact hc)))
                    (all (exists (Nat.succ (Nat.succ (Nat.succ (Nat.succ n))))) (exists o) (constructor)
                         (next (simp VsM.eval) (rw htg) (rw (<- hc)) (exact heq))
                         (next (rfl))))))))
          (next
            (constructor)
            ;; an answer of the target is the source's
            (next
              (intro N o heq)
              (simp VsM.eval :at heq)
              (cases N (zero (discriminate heq)) (succ [N1]
              (cases N1 (zero (discriminate heq)) (succ [N2]
              (cases N2 (zero (discriminate heq)) (succ [N3]
              (cases N3 (zero (discriminate heq)) (succ [n]
                (rw (VsM.ru.tgt_eq p g h sc n env es x (VsM.S.mk H VsM.Cost.zero List.nil)) :at heq)
                (have hc (VsM.ru.Rel (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)))
                                     (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))))
                  (exact (hcore n)))
                (have hsr (Eq (VsM.ev p g h sc (Nat.succ (Nat.succ n)) env (VsM.ru.src es x) (VsM.S.mk H VsM.Cost.zero List.nil))
                              (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))))
                  (exact (VsM.ru.src_eq p g h sc n env es x (VsM.S.mk H VsM.Cost.zero List.nil))))
                (revert heq)
                (generalize (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) B)
                (generalize (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) A)
                (intro heq hc hsr)
                (cases A
                  (ok [vS sS]
                    (cases B
                      (ok [vT sT]
                        (simp VsM.Res.toAns :at heq) (injection heq ho) (rw (<- ho))
                        (exists (Nat.succ (Nat.succ n))) (exists (VsM.ru.outOf vS sS))
                        (constructor)
                        (next (simp VsM.eval) (rw hsr) (try (rfl)))
                        (next (exact hc))))
                    (all (exfalso) (exact hc)))
                  (recur [vs s] (exfalso) (exact hc))
                  (stuck [c s] (exfalso) (exact hc)))
                (all (exists (Nat.succ (Nat.succ n))) (exists o) (constructor)
                     (next (simp VsM.eval) (rw hsr) (rw hc) (exact heq))
                     (next (rfl))))))))))))
            ;; neither side is stuck
            (next
              (intro N cl tr)
              (constructor)
              (next
                (intro hst) (simp VsM.eval :at hst)
                (cases N (zero (discriminate hst)) (succ [N1]
                (cases N1 (zero (discriminate hst)) (succ [n]
                  (rw (VsM.ru.src_eq p g h sc n env es x (VsM.S.mk H VsM.Cost.zero List.nil)) :at hst)
                  (have hc (VsM.ru.Rel (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)))
                                       (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))))
                    (exact (hcore n)))
                  (revert hst)
                  (generalize (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) B)
                  (generalize (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) A)
                  (intro hst hc)
                  (cases A
                    (ok [vS sS] (discriminate hst))
                    (recur [vs s] (exfalso) (exact hc))
                    (stuck [c2 s] (exfalso) (exact hc)))
                  (all (discriminate hst)))))))
              (next
                (intro hst) (simp VsM.eval :at hst)
                (cases N (zero (discriminate hst)) (succ [N1]
                (cases N1 (zero (discriminate hst)) (succ [N2]
                (cases N2 (zero (discriminate hst)) (succ [N3]
                (cases N3 (zero (discriminate hst)) (succ [n]
                  (rw (VsM.ru.tgt_eq p g h sc n env es x (VsM.S.mk H VsM.Cost.zero List.nil)) :at hst)
                  (have hc (VsM.ru.Rel (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil)))
                                       (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))))
                    (exact (hcore n)))
                  (revert hst)
                  (generalize (VsM.ru.tgtF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) B)
                  (generalize (VsM.ru.srcF p g h sc n env x (VsM.evArgs (VsM.ev p g h sc n) env es (VsM.S.mk H VsM.Cost.zero List.nil))) A)
                  (intro hst hc)
                  (cases A
                    (ok [vS sS] (cases B (ok [vT sT] (discriminate hst))) (all (exfalso) (exact hc)))
                    (recur [vs s] (exfalso) (exact hc))
                    (stuck [c2 s] (exfalso) (exact hc)))
                  (all (rw (<- hc) :at hst) (discriminate hst))))))))))))))))))))

    ;; ── theorem 3 ────────────────────────────────────────────────────────────────────────────────────────────────────────
    (theorem VsM.rewrite_sound
      [p VsM.Prog, G VsM.Ctx, q VsM.Rule, e VsM.E, hp (VsM.ProgOk p), ha (VsM.RuleApplies p G q e)]
      (VsM.Equiv p G e (VsM.applyRule q e))
      (cases ha
        (neverBuild [G es ht] (exact (VsM.nb.sound p G es hp ht)))
        (reuse [G es x t r hs hl hx ht] (exact (VsM.ru.sound p G es x t r hp hs hl hx ht)))))

    ;; ── theorem 2, its second half: an owned value updated in place is not observable ────────────────────────────────
    (theorem VsM.owned_update_unobservable
      [p VsM.Prog, G VsM.Ctx, e VsM.E, hp (VsM.ProgOk p), ha (VsM.RuleApplies p G VsM.Rule.reuse e)]
      (VsM.Equiv p G e (VsM.applyRule VsM.Rule.reuse e))
      (exact (VsM.rewrite_sound p G VsM.Rule.reuse e hp ha)))

    ;; ── theorem 4 over HasType and HasCost as they stand ─────────────────────────────────────────────────────────────
    (theorem VsM.ble0 [x Nat] (Eq (Nat.ble 0 x) true) (rfl))
    (theorem VsM.optLe0 [o (Option VsM.Lin), sz (List Nat)] (VsM.optLe 0 o sz)
      (cases o (none (exact True.intro)) (some [l] (exact (VsM.ble0 (VsM.Lin.at l sz))))))
    ;; every rule of HasCost leaves sigma absent
    (theorem VsM.HasCost.sigma [p VsM.Prog, G VsM.Ctx, e VsM.E, b VsM.Bound, hc (VsM.HasCost p G e b)]
      (Eq (VsM.Bound.sigma b) (the (Option VsM.Lin) Option.none))
      (cases hc
        (lit [G v b hs] (exact hs))
        (loc [G i b hs] (exact hs))
        (let1 [G e1 body t1 o1 b1 b2 b h1 h2 hle hs] (exact hs))
        (if1 [G c x y bc bx bw b hc hx hy hlx hly hs] (exact hs))
        (seq2 [G x y bx bw b hx hy hle hs] (exact hs))
        (prim2 [G op x y ta tb t r bx bw b ho hx hy hle hs] (exact hs))))

    (theorem VsM.cost_sound
      [p VsM.Prog, g VsM.Grant, h VsM.Host, s VsM.Sched, n Nat, G VsM.Ctx, e VsM.E, t VsM.Ty, r VsM.Row, b VsM.Bound,
       env (List VsM.V), H VsM.Heap,
       hp (VsM.ProgOk p), ht (VsM.HasType p G e t r), hc (VsM.HasCost p G e b), he (VsM.EnvTy H env G),
       hh (VsM.HeapOk H)]
      (forall [o VsM.Out, v VsM.V]
        (=> (Eq (VsM.eval p g h s n env e H) (VsM.Ans.done o))
            (=> (Eq (VsM.Out.r o) (VsM.R.ok v))
                (VsM.Within (VsM.Out.cost o) b s (VsM.sizes H env)))))
      (have hk (VsM.CKeeps (VsM.S.mk H VsM.Cost.zero List.nil) (VsM.ev p g h s n env e (VsM.S.mk H VsM.Cost.zero List.nil)))
        (exact (VsM.ckeeps_ev p g h s hp n G e t r env (VsM.S.mk H VsM.Cost.zero List.nil) ht he hh)))
      (have hs (Eq (VsM.Bound.sigma b) (the (Option VsM.Lin) Option.none)) (exact (VsM.HasCost.sigma p G e b hc)))
      (simp VsM.eval)
      (revert hk)
      (generalize (VsM.ev p g h s n env e (VsM.S.mk H VsM.Cost.zero List.nil)) res)
      (intro hk hs o v heq hr)
      (cases res
        (ok [v1 s1]
          (cases s1 (mk [H1 c1 tr1]
            (cases hk (intro [hal hli]
              (simp VsM.S.cost VsM.Res.state :at hal) (simp VsM.S.cost VsM.Res.state :at hli)
              (injection heq ho) (subst ho)
              (simp VsM.Within VsM.Out.cost VsM.S.cost)
              (rw hal) (rw hli) (rw hs)
              (constructor)
              (next (exact (VsM.ble0 (VsM.Lin.at (VsM.Bound.blocks b) (VsM.sizes H env)))))
              (next (constructor)
                    (next (exact (VsM.optLe0 (VsM.Bound.kept b) (VsM.sizes H env))))
                    (next (exact True.intro))))))))
        (thrown [v1 s1]
          (injection heq ho) (subst ho)
          (simp VsM.Out.r :at hr)
          (discriminate hr))
        (recur [vs s1] (discriminate heq))
        (timeout [s1] (discriminate heq))
        (noclaim [why s1] (discriminate heq))
        (stuck [cls s1] (discriminate heq))))])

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
