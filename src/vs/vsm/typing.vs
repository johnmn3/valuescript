(ns vs.vsm.typing
  "vs.vsm.typing — the judgments of docs/type-system/U6-vsm-model.md §2.4, as surface declarations (vs.vsm.surface)
   checked by vs.vsm.kernel over vs.vsm.model's environment.

   The vocabulary is the table's: VsM.Own, VsM.Row, VsM.Ty and VsM.Tys (one mutual block: P3 §5.2's names and PLAN
   §4's collections), VsM.Ctx, VsM.ValTy, VsM.EnvTy, VsM.HeapOk, VsM.OutTy, VsM.ProgOk and VsM.HasType, the
   declarative typing judgment, an inductive family in Prop, in one mutual block with VsM.HasTypes (expressions in
   order, at a list of types) and VsM.HasTypeB (a loop's body).

   HasType GROWS RULE BY RULE, and every theorem over it is exactly as strong as its rules (`coverage` counts them).
   Today it has a rule for a literal of a typed kind, a local, a var the program binds (at a type its value has in
   every heap), let, if and do, an if on a nilable local (the local narrowed in the then arm), a throw (at any type,
   where the row throws), eval (any: the model makes no claim on it), the long comparisons < <= > >= ==
   (VsM.OpTy2), and a loop whose bindings and value are scalar, whose body has no loop and whose row does not throw
   (loop1; its body is typed by HasTypeB: a recur in a let, if or do tail at the bindings' types, or an expression
   with no loop). What a rule needs of the heap and the program grows with it, so today:
     VsM.ValTy   the scalar kinds and `any` (VsM.ValTy0), and nilOr over them (nil, or the type's value); every other
                 type has no value yet (False)
     VsM.HeapOk  no cell at or past `next` (VsM.Fresh, the allocator's freshness); a freed cell has no holders
                 (VsM.FreedZero) and no queued block waits for the flush (VsM.Flushed): what a loop's scope close
                 reads, so that its keeps and its flush leave the tally as it was
     VsM.ProgOk  True: no rule reads the program's code yet (lam and app have no rule); glob's premises name the var's
                 value itself, so no typing of the program's vars is assumed
   A stronger HeapOk or ProgOk is a stronger hypothesis, added in the commit that adds the rule needing it.

   Groups 2-5's vocabulary is here too, each as §2.4 defines it: the tally (TallyInv, NoFreeWhileHeld, Balanced and
   the reachability they read), the rewrites (Rule, RuleApplies, applyRule, Equiv), cost (unit 7's Bound: Q, Lin,
   Lin.at; sizes, Within, HasCost) and capabilities (RowWithin, TraceWithin). RuleApplies and HasCost get a constructor per
   rule with that rule's proof, and hold of nothing else; `coverage` counts them. Today RuleApplies has two. Never-build
   (PLAN §5): (count (vector a …)) over arguments each typed in G is its arguments in order, then their count
   (VsM.rw.neverBuild, with VsM.lenEs, VsM.seqAll and VsM.AllTyped). Reuse (PLAN §4): (conj (vector a …) x) over
   arguments typed with a scalar type, x a literal or a local, is (persistent! (conj! (transient (vector a …)) x))
   (VsM.rw.reuse, with VsM.AllScalar, VsM.Ty.scalar and VsM.Leaf). HasCost has unit 7's rules over the forms HasType
   types: R1 (a literal, a local), R2 (a typed comparison, A = 0), R3 (let; a do), R4 (if), each with sigma absent.

   decls     the declarations, in order
   env       vs.vsm.model's environment with decls (built once)
   coverage  {:rules n :body-rules n :forms [E constructors with a rule] :e n :ops [ops with a rule] :op n
              :rules-applying [VsM.Rule constructors with an instance] :rule n :cost-rules n
              :unit1 (unit1-counts)}
   unit1-rules   unit 1's inference rules (vs.analyzer/ty-rules), each classed against HasType: [id class [ctors] why]
   unit1-counts  {:rules n :mirrored m :partial p :gap g :unmodelled u :algorithmic a}
   rule-table    the analyzer's rewrite names read as VsM.Rule's constructors, the one table (§3 step 10, §6 row 5)
   rule-of       an analyzer rewrite name's VsM.Rule constructor, or nil
   check-rewrites   every rewrite a pipeline description names, handed to the model under its rule's name:
                    {:rewrites n :instance-unchecked a :no-instance b :unmodelled c :no-such-rule d :rows […]}
   rewrites-line    \"VSM-REWRITES: rewrites <n> instance-unchecked <a> no-instance <b> unmodelled <c> no-such-rule <d>\""
  (:require [vs.vsm.kernel :as k]
            [vs.vsm.model :as m]
            [vs.vsm.surface :as surf]))

(def decls
  '[(inductive VsM.Own [] (owned) (borrowed) (shared))
    (structure VsM.Row [] (alloc Bool) (reads Bool) (writes Bool) (throws Bool) (io Bool) (spawns Bool)
               (caps (List (List Nat))))
    (mutual
     (inductive VsM.Ty []
       (tlong) (tdouble) (tboolean) (tchar) (tkeyword)
       (nilOr [t VsM.Ty]) (union [ts VsM.Tys]) (tuple [ts VsM.Tys]) (named [keys (List (List Nat))] [ts VsM.Tys])
       (struct [name (List Nat)]) (run [t VsM.Ty]) (any)
       (tvec [t VsM.Ty]) (tmap [k VsM.Ty] [v VsM.Ty]) (tset [t VsM.Ty]) (tseq [t VsM.Ty])
       (tfn [args VsM.Tys] [ret VsM.Ty] [row VsM.Row]) (tcell [t VsM.Ty]))
     (inductive VsM.Tys [] (tsnil) (tscons [t VsM.Ty] [rest VsM.Tys])))
    (def VsM.Ctx [] Type (List (Prod VsM.Ty VsM.Own)))

    (def VsM.HeapLe [H VsM.Heap, H2 VsM.Heap] Prop
      (forall [l Nat, b VsM.B] (=> (Eq (VsM.blkAt H l) (Option.some b)) (Eq (VsM.blkAt H2 l) (Option.some b)))))
    ;; no cell at or past `next`: the allocator's freshness
    (def VsM.Fresh [H VsM.Heap] Prop
      (forall [l Nat] (=> (Eq (Nat.ble (VsM.Heap.next H) l) true)
                          (Eq (VsM.blkAt H l) (the (Option VsM.B) Option.none)))))
    ;; a freed cell has no holders
    (def VsM.FreedZeroAt [c VsM.Cell] Prop
      (the Prop (match (VsM.Cell.st c) (freed (Eq (VsM.Cell.holders c) 0)) (_ True))))
    (def VsM.FreedZero [H VsM.Heap] Prop
      (forall [l Nat, c VsM.Cell] (=> (Eq (VsM.Heap.cell H l) (Option.some c)) (VsM.FreedZeroAt c))))
    ;; the flush frees nothing when no queued block has a count of zero
    (def VsM.QZ [cell VsM.Cell] Bool
      (VsM.and (VsM.St.isQueued (VsM.Cell.st cell))
               (VsM.and (Nat.beq (VsM.Cell.holders cell) 0) (VsM.not (VsM.Cell.kept cell)))))
    (def VsM.Flushed [H VsM.Heap] Prop (Eq (VsM.queuedZero (VsM.Heap.cells H)) (the (List Nat) List.nil)))
    ;; a heap between two steps: fresh past `next`, no freed cell held, nothing queued for the flush (what a loop's
    ;; scope close reads)
    (def VsM.HeapOk [H VsM.Heap] Prop (And (VsM.Fresh H) (And (VsM.FreedZero H) (VsM.Flushed H))))
    (def VsM.IsLong [H VsM.Heap, v VsM.V] Prop (exists [i Int] (Eq (VsM.numOf H v) (VsM.Num.long i))))
    (def VsM.IsDouble [H VsM.Heap, v VsM.V] Prop (exists [x Nat] (Eq (VsM.numOf H v) (VsM.Num.dbl x))))
    ;; a scalar's value, or any value; no other type has one here
    (def VsM.ValTy0 [H VsM.Heap, v VsM.V, t VsM.Ty] Prop
      (match t
        (tlong (VsM.IsLong H v))
        (tdouble (VsM.IsDouble H v))
        (tboolean (exists [b Bool] (Eq v (VsM.V.vbool b))))
        (tchar (exists [c Nat] (Eq v (VsM.V.vchar c))))
        (tkeyword (exists [k (List Nat)] (Eq v (VsM.V.vkw k))))
        (any True)
        (_ False)))
    ;; ValTy0, and nilOr over it: nil, or a value of the type under it
    (def VsM.ValTy [H VsM.Heap, v VsM.V, t VsM.Ty] Prop
      (match t
        ((nilOr t0) (Or (Eq v VsM.V.vnil) (VsM.ValTy0 H v t0)))
        (_ (VsM.ValTy0 H v t))))
    (defrec VsM.EnvTy [H VsM.Heap] (env (List VsM.V)) [G (List (Prod VsM.Ty VsM.Own))] Prop
      (nil (match G (nil True) ((cons b G1) False)))
      ((cons v rest) (match G (nil False) ((cons b G1) (match b ((mk t o) (And (VsM.ValTy H v t) (rec rest G1))))))))
    (def VsM.ProgOk [p VsM.Prog] Prop True)
    ;; the context with slot i's binding replaced (a narrowed local)
    (defrec VsM.ctxSet [] (G (List (Prod VsM.Ty VsM.Own))) [i Nat, b (Prod VsM.Ty VsM.Own)] (List (Prod VsM.Ty VsM.Own))
      (nil List.nil)
      ((cons c t) (match i (zero (List.cons b t)) ((succ j) (List.cons c (rec t j b))))))

    (inductive VsM.LitTy [] :type (=> VsM.V VsM.Ty Prop)
      (vnil [t VsM.Ty] :to (VsM.LitTy VsM.V.vnil (VsM.Ty.nilOr t)))
      (long [i Int] :to (VsM.LitTy (VsM.V.vlong i) VsM.Ty.tlong))
      (double [x Nat] :to (VsM.LitTy (VsM.V.vdouble x) VsM.Ty.tdouble))
      (bool [b Bool] :to (VsM.LitTy (VsM.V.vbool b) VsM.Ty.tboolean))
      (char [c Nat] :to (VsM.LitTy (VsM.V.vchar c) VsM.Ty.tchar))
      (kw [k (List Nat)] :to (VsM.LitTy (VsM.V.vkw k) VsM.Ty.tkeyword))
      (any [v VsM.V] :to (VsM.LitTy v VsM.Ty.any)))

    (inductive VsM.OpTy2 [] :type (=> VsM.Op VsM.Ty VsM.Ty VsM.Ty VsM.Row Prop)
      (lt [r VsM.Row] :to (VsM.OpTy2 VsM.Op.lt VsM.Ty.tlong VsM.Ty.tlong VsM.Ty.tboolean r))
      (le [r VsM.Row] :to (VsM.OpTy2 VsM.Op.le VsM.Ty.tlong VsM.Ty.tlong VsM.Ty.tboolean r))
      (gt [r VsM.Row] :to (VsM.OpTy2 VsM.Op.gt VsM.Ty.tlong VsM.Ty.tlong VsM.Ty.tboolean r))
      (ge [r VsM.Row] :to (VsM.OpTy2 VsM.Op.ge VsM.Ty.tlong VsM.Ty.tlong VsM.Ty.tboolean r))
      (numEquals [r VsM.Row] :to (VsM.OpTy2 VsM.Op.numEquals VsM.Ty.tlong VsM.Ty.tlong VsM.Ty.tboolean r)))

    ;; a type of one word: a long, a double, a boolean, a char, a keyword
    (def VsM.Ty.scalar [t VsM.Ty] Bool
      (match t (tlong true) (tdouble true) (tboolean true) (tchar true) (tkeyword true) (_ false)))
    (defrec VsM.allScalar [] (ts (List VsM.Ty)) [] Bool
      (nil true)
      ((cons t rest) (VsM.and (VsM.Ty.scalar t) (rec rest))))
    ;; an expression with no loop in it
    (defrec-mutual []
      (VsM.noLoop (e VsM.E) [] Bool
        ((lit v) true) ((loc i) true) ((glob name) true)
        ((let1 e1 body) (VsM.and (rec e1) (rec body)))
        ((if1 c a b) (VsM.and (rec c) (VsM.and (rec a) (rec b))))
        ((seq2 a b) (VsM.and (rec a) (rec b)))
        ((lam code arity caps) true)
        ((app f args) (VsM.and (rec f) (rec args)))
        ((prim op args) (rec args))
        ((primRaw op args) (rec args))
        ((loop1 inits body) false)
        ((recur1 args) (rec args))
        ((throw1 e1) (rec e1))
        ((try1 body handler) (VsM.and (rec body) (rec handler)))
        ((host cap op args) (rec args))
        ((evalf form) true)
        ((resolve name) (rec name))
        ((cast t e1) (rec e1)))
      (VsM.noLoops (es VsM.Es) [] Bool
        (enil true)
        ((econs e rest) (VsM.and (rec e) (rec rest)))))
    ;; a loop's body sees its bindings as locals, the last one local 0 (VsM.evLoop's revAppend)
    (defrec VsM.ctxOf [] (ts (List VsM.Ty)) [G VsM.Ctx] VsM.Ctx
      (nil G)
      ((cons t rest) (rec rest (List.cons (Prod.mk t VsM.Own.borrowed) G))))

    ;; HasType, with HasTypes (expressions in order, at a list of types) and HasTypeB (a loop's body: a recur in a tail
    ;; position, at the loop's binding types ts, or an expression with no loop)
    (mutual
     (inductive VsM.HasType [p VsM.Prog] :type (=> VsM.Ctx VsM.E VsM.Ty VsM.Row Prop)
      (lit [G VsM.Ctx] [v VsM.V] [t VsM.Ty] [r VsM.Row] [hv (VsM.LitTy v t)]
           :to (VsM.HasType p G (VsM.E.lit v) t r))
      (loc [G VsM.Ctx] [i Nat] [t VsM.Ty] [o VsM.Own] [r VsM.Row]
           [hi (Eq (explicit VsM.nth (Prod VsM.Ty VsM.Own) G i) (Option.some (Prod.mk t o)))]
           :to (VsM.HasType p G (VsM.E.loc i) t r))
      ;; a var the program binds, at a type its value has in every heap: unit 1's var rules (a var's own value is
      ;; the program's, so its type cannot lean on the heap a run starts from)
      (glob [G VsM.Ctx] [name (List Nat)] [v VsM.V] [t VsM.Ty] [r VsM.Row]
            [hn (Eq (VsM.varAt (VsM.Prog.vars p) name) (Option.some v))] [hv (forall [H VsM.Heap] (VsM.ValTy H v t))]
            :to (VsM.HasType p G (VsM.E.glob name) t r))
      ;; a throw at any type, where the row throws: unit 1's recur-throw types it :none, below every type
      (throw1 [G VsM.Ctx] [e1 VsM.E] [t1 VsM.Ty] [t VsM.Ty] [r VsM.Row]
              [h1 (VsM.HasType p G e1 t1 r)] [hth (Eq (VsM.Row.throws r) true)]
              :to (VsM.HasType p G (VsM.E.throw1 e1) t r))
      ;; eval is any: the model makes no claim on it (noclaim), unit 1's eval
      (evalf [G VsM.Ctx] [form VsM.E] [r VsM.Row]
             :to (VsM.HasType p G (VsM.E.evalf form) VsM.Ty.any r))
      (let1 [G VsM.Ctx] [e1 VsM.E] [body VsM.E] [t1 VsM.Ty] [o1 VsM.Own] [t VsM.Ty] [r VsM.Row]
            [h1 (VsM.HasType p G e1 t1 r)] [h2 (VsM.HasType p (List.cons (Prod.mk t1 o1) G) body t r)]
            :to (VsM.HasType p G (VsM.E.let1 e1 body) t r))
      (if1 [G VsM.Ctx] [c VsM.E] [a VsM.E] [b VsM.E] [tc VsM.Ty] [t VsM.Ty] [r VsM.Row]
           [hc (VsM.HasType p G c tc r)] [ha (VsM.HasType p G a t r)] [hb (VsM.HasType p G b t r)]
           :to (VsM.HasType p G (VsM.E.if1 c a b) t r))
      ;; occurrence typing: (if x a b) on a local x of type nilOr t0 has x at t0 in a (unit 1's occ-nil, its x case)
      (ifNil [G VsM.Ctx] [i Nat] [t0 VsM.Ty] [o VsM.Own] [a VsM.E] [b VsM.E] [t VsM.Ty] [r VsM.Row]
             [hi (Eq (explicit VsM.nth (Prod VsM.Ty VsM.Own) G i) (Option.some (Prod.mk (VsM.Ty.nilOr t0) o)))]
             [ha (VsM.HasType p (VsM.ctxSet G i (Prod.mk t0 o)) a t r)] [hb (VsM.HasType p G b t r)]
             :to (VsM.HasType p G (VsM.E.if1 (VsM.E.loc i) a b) t r))
      (seq2 [G VsM.Ctx] [a VsM.E] [b VsM.E] [ta VsM.Ty] [t VsM.Ty] [r VsM.Row]
            [ha (VsM.HasType p G a ta r)] [hb (VsM.HasType p G b t r)]
            :to (VsM.HasType p G (VsM.E.seq2 a b) t r))
      (prim2 [G VsM.Ctx] [op VsM.Op] [a VsM.E] [b VsM.E] [ta VsM.Ty] [tb VsM.Ty] [t VsM.Ty] [r VsM.Row]
             [ho (VsM.OpTy2 op ta tb t r)] [ha (VsM.HasType p G a ta r)] [hb (VsM.HasType p G b tb r)]
             :to (VsM.HasType p G (VsM.E.prim op (VsM.Es.econs a (VsM.Es.econs b VsM.Es.enil))) t r))
      ;; a loop over scalar bindings, at a scalar type, whose body has no loop and whose row does not throw (unit 1's
      ;; loop, its scalar case: a thrown value leaves the loop's scope kept, and a kept value of any type can reach a
      ;; cell the close frees)
      (loop1 [G VsM.Ctx] [inits VsM.Es] [body VsM.E] [ts (List VsM.Ty)] [t VsM.Ty] [r VsM.Row]
             [hi (VsM.HasTypes p G inits ts r)] [hb (VsM.HasTypeB p (VsM.ctxOf ts G) ts body t r)]
             [hs (Eq (VsM.allScalar ts) true)] [ht (Eq (VsM.Ty.scalar t) true)] [hth (Eq (VsM.Row.throws r) false)]
             :to (VsM.HasType p G (VsM.E.loop1 inits body) t r)))
     (inductive VsM.HasTypes [p VsM.Prog] :type (=> VsM.Ctx VsM.Es (List VsM.Ty) VsM.Row Prop)
      (enil [G VsM.Ctx] [r VsM.Row] :to (VsM.HasTypes p G VsM.Es.enil (the (List VsM.Ty) List.nil) r))
      (econs [G VsM.Ctx] [e VsM.E] [rest VsM.Es] [t VsM.Ty] [ts (List VsM.Ty)] [r VsM.Row]
             [h1 (VsM.HasType p G e t r)] [h2 (VsM.HasTypes p G rest ts r)]
             :to (VsM.HasTypes p G (VsM.Es.econs e rest) (List.cons t ts) r)))
     (inductive VsM.HasTypeB [p VsM.Prog] :type (=> VsM.Ctx (List VsM.Ty) VsM.E VsM.Ty VsM.Row Prop)
      (embed [G VsM.Ctx] [ts (List VsM.Ty)] [e VsM.E] [t VsM.Ty] [r VsM.Row]
             [h (VsM.HasType p G e t r)] [hn (Eq (VsM.noLoop e) true)]
             :to (VsM.HasTypeB p G ts e t r))
      ;; unit 1's recur: in a tail, its arguments at the loop's binding types
      (recur [G VsM.Ctx] [ts (List VsM.Ty)] [args VsM.Es] [t VsM.Ty] [r VsM.Row]
             [h (VsM.HasTypes p G args ts r)] [hn (Eq (VsM.noLoops args) true)]
             :to (VsM.HasTypeB p G ts (VsM.E.recur1 args) t r))
      (let1 [G VsM.Ctx] [ts (List VsM.Ty)] [e1 VsM.E] [body VsM.E] [t1 VsM.Ty] [o1 VsM.Own] [t VsM.Ty] [r VsM.Row]
            [h1 (VsM.HasType p G e1 t1 r)] [hn (Eq (VsM.noLoop e1) true)]
            [h2 (VsM.HasTypeB p (List.cons (Prod.mk t1 o1) G) ts body t r)]
            :to (VsM.HasTypeB p G ts (VsM.E.let1 e1 body) t r))
      (if1 [G VsM.Ctx] [ts (List VsM.Ty)] [c VsM.E] [a VsM.E] [b VsM.E] [tc VsM.Ty] [t VsM.Ty] [r VsM.Row]
           [hc (VsM.HasType p G c tc r)] [hn (Eq (VsM.noLoop c) true)]
           [ha (VsM.HasTypeB p G ts a t r)] [hb (VsM.HasTypeB p G ts b t r)]
           :to (VsM.HasTypeB p G ts (VsM.E.if1 c a b) t r))
      (seq2 [G VsM.Ctx] [ts (List VsM.Ty)] [a VsM.E] [b VsM.E] [ta VsM.Ty] [t VsM.Ty] [r VsM.Row]
            [ha (VsM.HasType p G a ta r)] [hn (Eq (VsM.noLoop a) true)] [hb (VsM.HasTypeB p G ts b t r)]
            :to (VsM.HasTypeB p G ts (VsM.E.seq2 a b) t r))))

    (def VsM.OutTy [o VsM.Out, t VsM.Ty, r VsM.Row] Prop
      (match (VsM.Out.r o)
        ((ok v) (VsM.ValTy (VsM.Out.heap o) v t))
        ((thrown v) (Eq (VsM.Row.throws r) true))))

    ;; ── group 2: the tally (memory-model.md THE TALLY) ──────────────────────────────────────────────────────────
    (defrec VsM.countIn [] (ls (List Nat)) [l Nat] Nat
      (nil 0)
      ((cons x t) (if (Nat.beq x l) (Nat.succ (rec t l)) (rec t l))))
    (defrec VsM.memN [] (ls (List Nat)) [l Nat] Bool
      (nil false)
      ((cons x t) (VsM.or (Nat.beq x l) (rec t l))))
    (defrec VsM.removeN [] (ls (List Nat)) [l Nat] (List Nat)
      (nil List.nil)
      ((cons x t) (if (Nat.beq x l) (rec t l) (List.cons x (rec t l)))))
    ;; the holders a heap counts for l: one per slot of a block not yet freed that references l (a queued block still
    ;; holds its children until the flush frees it), and one per keep of an open scope
    (defrec VsM.heldBy [] (cs (List (Prod Nat VsM.Cell))) [l Nat] Nat
      (nil 0)
      ((cons c t) (match c
                    ((mk m cell) (match (VsM.Cell.st cell)
                                   (freed (rec t l))
                                   (_ (Nat.add (VsM.countIn (VsM.children (VsM.Cell.blk cell)) l) (rec t l))))))))
    (defrec VsM.keptBy [] (scs (List VsM.Scope)) [l Nat] Nat
      (nil 0)
      ((cons sc t) (Nat.add (VsM.countIn (VsM.Scope.keeps sc) l) (rec t l))))
    (def VsM.counted [H VsM.Heap, l Nat] Nat
      (Nat.add (VsM.heldBy (VsM.Heap.cells H) l) (VsM.keptBy (VsM.Heap.scopes H) l)))
    ;; a live block's holders are its counted holders; a queued block has none and is counted by nothing; nothing
    ;; counts a freed block
    (def VsM.TallyInv [H VsM.Heap] Prop
      (forall [l Nat, c VsM.Cell]
        (=> (Eq (VsM.Heap.cell H l) (Option.some c))
            (the Prop
                 (match (VsM.Cell.st c)
                   (live (Eq (VsM.Cell.holders c) (VsM.counted H l)))
                   ((queued ep) (And (Eq (VsM.Cell.holders c) 0) (Eq (VsM.counted H l) 0)))
                   (freed (Eq (VsM.counted H l) 0)))))))
    ;; a trace oldest first (as VsM.Res.toAns gives an answer's), with the locations freed and not allocated again: a
    ;; free finds no holder and names a location not already freed; no hold, drop, queue or won CAS names a freed
    ;; location before its new alloc
    (defrec VsM.nfwh [] (tr (List VsM.Ev)) [dead (List Nat)] Bool
      (nil true)
      ((cons ev t)
       (match ev
         ((alloc l cls) (rec t (VsM.removeN dead l)))
         ((hold l) (VsM.and (VsM.not (VsM.memN dead l)) (rec t dead)))
         ((drop l) (VsM.and (VsM.not (VsM.memN dead l)) (rec t dead)))
         ((queue l ep) (VsM.and (VsM.not (VsM.memN dead l)) (rec t dead)))
         ((free l c) (VsM.and (Nat.beq c 0) (VsM.and (VsM.not (VsM.memN dead l)) (rec t (List.cons l dead)))))
         ((casWon l ep) (VsM.and (VsM.not (VsM.memN dead l)) (rec t dead)))
         (_ (rec t dead)))))
    (def VsM.NoFreeWhileHeld [tr (List VsM.Ev)] Prop (Eq (VsM.nfwh tr List.nil) true))
    ;; the roots of a heap: every live cell or var block (bcell), every block the run keeps (RUN-KEPT: allocated with
    ;; no scope open), every keep of an open scope
    (def VsM.B.isCell [b VsM.B] Bool (match b ((bcell kind v) true) (_ false)))
    (defrec VsM.rootCells [] (cs (List (Prod Nat VsM.Cell))) [] (List Nat)
      (nil List.nil)
      ((cons c t) (match c
                    ((mk l cell)
                     (if (VsM.and (VsM.St.isLive (VsM.Cell.st cell))
                                  (VsM.or (VsM.Cell.kept cell) (VsM.B.isCell (VsM.Cell.blk cell))))
                       (List.cons l (rec t))
                       (rec t))))))
    (defrec VsM.scopeKeeps [] (scs (List VsM.Scope)) [] (List Nat)
      (nil List.nil)
      ((cons sc t) (VsM.append (VsM.Scope.keeps sc) (rec t))))
    (def VsM.R.refs [r VsM.R] (List Nat) (match r ((ok v) (VsM.refOf v)) ((thrown v) (VsM.refOf v))))
    (def VsM.Out.roots [o VsM.Out] (List Nat)
      (VsM.append (VsM.R.refs (VsM.Out.r o))
                  (VsM.append (VsM.rootCells (VsM.Heap.cells (VsM.Out.heap o)))
                              (VsM.scopeKeeps (VsM.Heap.scopes (VsM.Out.heap o))))))
    (inductive VsM.Reach [H VsM.Heap, roots (List Nat)] :type (=> Nat Prop)
      (root [l Nat] [h (Eq (VsM.memN roots l) true)] :to (VsM.Reach H roots l))
      (child [m Nat] [b VsM.B] [l Nat] [hm (VsM.Reach H roots m)] [hb (Eq (VsM.blkAt H m) (Option.some b))]
             [hl (Eq (VsM.memN (VsM.children b) l) true)] :to (VsM.Reach H roots l)))
    ;; nothing leaks: a block live in the output and absent from the input is reachable from the result or a root
    (def VsM.Balanced [H VsM.Heap, o VsM.Out] Prop
      (forall [l Nat, c VsM.Cell]
        (=> (Eq (VsM.Heap.cell (VsM.Out.heap o) l) (Option.some c))
            (=> (Eq (VsM.St.isLive (VsM.Cell.st c)) true)
                (=> (Eq (VsM.Heap.cell H l) (the (Option VsM.Cell) Option.none))
                    (VsM.Reach (VsM.Out.heap o) (VsM.Out.roots o) l))))))

    ;; ── group 3: the rewrites of PLAN §5-6, and what keeps a program's meaning ──────────────────────────────────
    (inductive VsM.Rule [] (unbox) (neverBuild) (reuse) (fuseMapMap) (fuseMapFilter) (fuseCat) (fuseTake) (intoSink))
    ;; the arguments' count, the arguments in sequence before k, and every argument typed in G
    (defrec VsM.lenEs [] (es VsM.Es) [] Nat (enil 0) ((econs e rest) (Nat.succ (rec rest))))
    (defrec VsM.seqAll [] (es VsM.Es) [k VsM.E] VsM.E (enil k) ((econs e rest) (VsM.E.seq2 e (rec rest k))))
    (defrec VsM.AllTyped [p VsM.Prog, G VsM.Ctx] (es VsM.Es) [] Prop
      (enil True)
      ((econs e rest) (And (exists [t VsM.Ty] (exists [r VsM.Row] (VsM.HasType p G e t r))) (rec rest))))
    ;; never-build (PLAN §5): a vector built only to be counted is never built. (count (vector a …)) is its arguments in
    ;; order, then their count
    (def VsM.rw.neverBuild [e VsM.E] VsM.E
      (match e
        ((prim op args)
         (match op
           (count
            (match args
              (enil e)
              ((econs x rest)
               (match rest
                 (enil (match x
                         ((prim op2 inner)
                          (match op2
                            (vector (VsM.seqAll inner (VsM.E.lit (VsM.V.vlong (Int.ofNat (VsM.lenEs inner))))))
                            (_ e)))
                         (_ e)))
                 ((econs y z) e)))))
           (_ e)))
        (_ e)))
    ;; reuse (PLAN §4, ownership: an owned value used once is updated in place, a transient with no `transient` call):
    ;; a vector built only to have one item conj'd onto it is owned, so the conj is a push onto its builder —
    ;; (conj (vector a …) x) is (persistent! (conj! (transient (vector a …)) x)). The arguments are typed with a scalar
    ;; type (a long, a double, a boolean, a char, a keyword; VsM.Ty.scalar), and x is a literal or a local, typed the
    ;; same way
    (defrec VsM.AllScalar [p VsM.Prog, G VsM.Ctx] (es VsM.Es) [] Prop
      (enil True)
      ((econs e rest) (And (exists [t VsM.Ty] (exists [r VsM.Row]
                             (And (Eq (VsM.Ty.scalar t) true) (VsM.HasType p G e t r))))
                           (rec rest))))
    (inductive VsM.Leaf [] :type (=> VsM.E Prop)
      (lit [v VsM.V] :to (VsM.Leaf (VsM.E.lit v)))
      (loc [i Nat] :to (VsM.Leaf (VsM.E.loc i))))
    (def VsM.rw.reuse [e VsM.E] VsM.E
      (match e
        ((prim op args)
         (match op
           (conj
            (match args
              (enil e)
              ((econs a rest)
               (match rest
                 (enil e)
                 ((econs x more)
                  (match more
                    (enil (match a
                            ((prim op2 inner)
                             (match op2
                               (vector
                                (VsM.E.prim VsM.Op.persistent
                                  (VsM.Es.econs
                                    (VsM.E.prim VsM.Op.conjT
                                      (VsM.Es.econs (VsM.E.prim VsM.Op.transient (VsM.Es.econs a VsM.Es.enil))
                                                    (VsM.Es.econs x VsM.Es.enil)))
                                    VsM.Es.enil)))
                               (_ e)))
                            (_ e)))
                    ((econs y z) e)))))))
           (_ e)))
        (_ e)))
    ;; where a rule applies: one constructor per rule with an instance, added with that rule's proof
    (inductive VsM.RuleApplies [p VsM.Prog] :type (=> VsM.Ctx VsM.Rule VsM.E Prop)
      (neverBuild [G VsM.Ctx] [es VsM.Es] [ht (VsM.AllTyped p G es)]
                  :to (VsM.RuleApplies p G VsM.Rule.neverBuild
                                       (VsM.E.prim VsM.Op.count (VsM.Es.econs (VsM.E.prim VsM.Op.vector es) VsM.Es.enil))))
      (reuse [G VsM.Ctx] [es VsM.Es] [x VsM.E] [t VsM.Ty] [r VsM.Row] [hs (VsM.AllScalar p G es)] [hl (VsM.Leaf x)]
             [hx (VsM.HasType p G x t r)] [ht (Eq (VsM.Ty.scalar t) true)]
             :to (VsM.RuleApplies p G VsM.Rule.reuse
                                  (VsM.E.prim VsM.Op.conj (VsM.Es.econs (VsM.E.prim VsM.Op.vector es)
                                                                        (VsM.Es.econs x VsM.Es.enil))))))
    ;; the rewrite: a rule with no instance in VsM.RuleApplies rewrites nothing
    (def VsM.applyRule [q VsM.Rule, e VsM.E] VsM.E
      (match q (unbox e) (neverBuild (VsM.rw.neverBuild e)) (reuse (VsM.rw.reuse e)) (fuseMapMap e) (fuseMapFilter e)
                (fuseCat e) (fuseTake e) (intoSink e)))
    ;; what a run shows: how it ended, the value it answered as location-free data, and the host calls it made
    (defrec VsM.hostEvs [] (tr (List VsM.Ev)) [] (List VsM.Ev)
      (nil List.nil)
      ((cons ev t) (match ev ((host cap op args) (List.cons ev (rec t))) (_ (rec t)))))
    (def VsM.R.isOk [r VsM.R] Bool (match r ((ok v) true) ((thrown v) false)))
    (def VsM.R.val [r VsM.R] VsM.V (match r ((ok v) v) ((thrown v) v)))
    (def VsM.Out.obs [o VsM.Out] (Prod (Prod Bool (Option VsM.D)) (List VsM.Ev))
      (Prod.mk (Prod.mk (VsM.R.isOk (VsM.Out.r o)) (VsM.observe (VsM.Out.heap o) (VsM.R.val (VsM.Out.r o))))
               (VsM.hostEvs (VsM.Out.trace o))))
    ;; for every typed environment, heap, grant, oracle and schedule: an answer on either side is answered by the other
    ;; at some fuel with the same observation, and neither side is stuck
    (def VsM.Equiv [p VsM.Prog, G VsM.Ctx, e1 VsM.E, e2 VsM.E] Prop
      (forall [g VsM.Grant, h VsM.Host, sc VsM.Sched, env (List VsM.V), H VsM.Heap]
        (=> (VsM.EnvTy H env G)
            (=> (VsM.HeapOk H)
                (And (forall [n Nat, o VsM.Out]
                       (=> (Eq (VsM.eval p g h sc n env e1 H) (VsM.Ans.done o))
                           (exists [m Nat] (exists [o2 VsM.Out]
                             (And (Eq (VsM.eval p g h sc m env e2 H) (VsM.Ans.done o2))
                                  (Eq (VsM.Out.obs o) (VsM.Out.obs o2)))))))
                     (And (forall [n Nat, o VsM.Out]
                            (=> (Eq (VsM.eval p g h sc n env e2 H) (VsM.Ans.done o))
                                (exists [m Nat] (exists [o1 VsM.Out]
                                  (And (Eq (VsM.eval p g h sc m env e1 H) (VsM.Ans.done o1))
                                       (Eq (VsM.Out.obs o1) (VsM.Out.obs o)))))))
                          (forall [n Nat, c (List Nat), tr (List VsM.Ev)]
                            (And (Not (Eq (VsM.eval p g h sc n env e1 H) (VsM.Ans.stuck c tr)))
                                 (Not (Eq (VsM.eval p g h sc n env e2 H) (VsM.Ans.stuck c tr)))))))))))

    ;; ── group 4: cost — unit 7's VsM.Bound (in/u7.md 10:53 PM ET 2026-12-11, ruled 11:05 PM ET) ─────────────────
    ;; a bound is AARA's linear fragment, one per definition and arity: each component c0 + Σᵢ coefs[i]·|xᵢ| over the
    ;; parameters in order, exact non-negative rationals (den > 0)
    (structure VsM.Q [] (num Nat) (den Nat))
    (structure VsM.Lin [] (c0 VsM.Q) (coefs (List VsM.Q)))
    (structure VsM.Bound [] (blocks VsM.Lin) (c15 (Option VsM.Lin)) (kept (Option VsM.Lin)) (sigma (Option VsM.Lin)))
    (def VsM.Q.add [a VsM.Q, b VsM.Q] VsM.Q
      (match a ((mk n1 d1) (match b ((mk n2 d2) (VsM.Q.mk (Nat.add (Nat.mul n1 d2) (Nat.mul n2 d1)) (Nat.mul d1 d2)))))))
    (def VsM.Q.scale [a VsM.Q, k Nat] VsM.Q (match a ((mk n d) (VsM.Q.mk (Nat.mul n k) d))))
    (defrec VsM.Lin.sum [] (coefs (List VsM.Q)) [sz (List Nat)] VsM.Q
      (nil (VsM.Q.mk 0 1))
      ((cons q t) (match sz (nil (VsM.Q.mk 0 1)) ((cons x u) (VsM.Q.add (VsM.Q.scale q x) (rec t u))))))
    ;; ⌊c0 + Σᵢ coefs[i]·sz[i]⌋: an integer n is ≤ the bound exactly when n ≤ its floor
    (def VsM.Lin.at [l VsM.Lin, sz (List Nat)] Nat
      (match l ((mk c0 coefs) (match (VsM.Q.add c0 (VsM.Lin.sum coefs sz)) ((mk n d) (Nat.div n d))))))
    (defrec VsM.sumN [] (k Nat) [xs (List Nat)] Nat
      (zero 0)
      ((succ j) (match xs (nil 0) ((cons x t) (Nat.add x (rec j t))))))
    (defrec VsM.dot [] (ws (List Nat)) [xs (List Nat)] Nat
      (nil 0)
      ((cons w t) (match xs (nil 0) ((cons x u) (Nat.add (Nat.mul w x) (rec t u))))))
    (def VsM.optLe [n Nat, o (Option VsM.Lin), sz (List Nat)] Prop
      (match o (none True) ((some l) (Eq (Nat.ble n (VsM.Lin.at l sz)) true))))
    ;; a run's cost is within a bound: its blocks in classes 0-14 (allocated, not net), its live blocks when kept is
    ;; given, and its weighted op count when sigma is given. No per-class split; c15 stays outside (VsM.Cost has no bytes)
    (def VsM.Within [c VsM.Cost, b VsM.Bound, s VsM.Sched, sz (List Nat)] Prop
      (And (Eq (Nat.ble (VsM.sumN 15 (VsM.Cost.allocs c)) (VsM.Lin.at (VsM.Bound.blocks b) sz)) true)
       (And (VsM.optLe (VsM.Cost.live c) (VsM.Bound.kept b) sz)
            (VsM.optLe (VsM.dot (VsM.Sched.weights s) (VsM.Cost.ops c)) (VsM.Bound.sigma b) sz))))
    ;; an input's size (unit 7 §2.3): a counted value its count (a string's in UTF-16 units, the List Nat VsM keeps), a
    ;; long max(0,i), another finite number max(0,⌈x⌉); anything else 0
    (def VsM.ceilQ [n Int, d Int] Nat
      (match n ((ofNat a) (match d ((ofNat b) (Nat.div (Nat.add a (Nat.pred b)) b)) ((negSucc b) 0))) ((negSucc a) 0)))
    (def VsM.ceilF [m Nat, x Int] Nat
      (match x
        ((ofNat k) (Nat.mul m (VsM.pow2 k)))
        ((negSucc k) (Nat.div (Nat.add m (Nat.pred (VsM.pow2 (Nat.succ k)))) (VsM.pow2 (Nat.succ k))))))
    (def VsM.sizeD [bits Nat] Nat
      (match (VsM.F.unpack bits) (nan 0) ((inf neg) 0) ((fin neg m x) (if neg 0 (VsM.ceilF m x)))))
    (def VsM.sizeB [b VsM.B] Nat
      (match b
        ((bstr x) (VsM.len x)) ((bbin x) (VsM.len x)) ((bvec x) (VsM.len x)) ((bmap a x) (VsM.len x))
        ((bset x) (VsM.len x)) ((blist x) (VsM.len x)) ((btrans k l x) (VsM.len x))
        ((bbox v) (match v ((vlong i) (VsM.Int.toNat i)) ((vdouble bits) (VsM.sizeD bits)) (_ 0)))
        ((bexact k n d) (VsM.ceilQ n d)) (_ 0)))
    (def VsM.sizeV [H VsM.Heap, v VsM.V] Nat
      (match v
        ((vlong i) (VsM.Int.toNat i)) ((vdouble bits) (VsM.sizeD bits))
        ((vref l) (match (VsM.blkAt H l) (none 0) ((some b) (VsM.sizeB b)))) (_ 0)))
    (defrec VsM.sizes [H VsM.Heap] (env (List VsM.V)) [] (List Nat)
      (nil List.nil)
      ((cons v t) (List.cons (VsM.sizeV H v) (rec t))))
    ;; the rules' arithmetic, vs.cost.check's: exact rationals compared by cross-multiplying; linear forms added and
    ;; compared term by term (lf+, lf<=), a missing coefficient 0; an absent component bounds nothing
    (def VsM.Q.le [a VsM.Q, b VsM.Q] Bool
      (match a ((mk n1 d1) (match b ((mk n2 d2) (Nat.ble (Nat.mul n1 d2) (Nat.mul n2 d1)))))))
    (defrec VsM.coefsAdd [] (xs (List VsM.Q)) [ys (List VsM.Q)] (List VsM.Q)
      (nil ys)
      ((cons x t) (match ys (nil (List.cons x t)) ((cons y u) (List.cons (VsM.Q.add x y) (rec t u))))))
    (defrec VsM.coefsLe [] (xs (List VsM.Q)) [ys (List VsM.Q)] Bool
      (nil true)
      ((cons x t) (match ys
                    (nil (VsM.and (VsM.Q.le x (VsM.Q.mk 0 1)) (rec t ys)))
                    ((cons y u) (VsM.and (VsM.Q.le x y) (rec t u))))))
    (def VsM.Lin.add [a VsM.Lin, b VsM.Lin] VsM.Lin
      (VsM.Lin.mk (VsM.Q.add (VsM.Lin.c0 a) (VsM.Lin.c0 b)) (VsM.coefsAdd (VsM.Lin.coefs a) (VsM.Lin.coefs b))))
    (def VsM.Lin.le [a VsM.Lin, b VsM.Lin] Bool
      (VsM.and (VsM.Q.le (VsM.Lin.c0 a) (VsM.Lin.c0 b)) (VsM.coefsLe (VsM.Lin.coefs a) (VsM.Lin.coefs b))))
    (def VsM.optAdd [a (Option VsM.Lin), b (Option VsM.Lin)] (Option VsM.Lin)
      (match a
        (none (the (Option VsM.Lin) Option.none))
        ((some x) (match b (none (the (Option VsM.Lin) Option.none)) ((some y) (Option.some (VsM.Lin.add x y)))))))
    ;; does b bound what a bounds: b absent, or both present and a ≤ b
    (def VsM.optLinLe [a (Option VsM.Lin), b (Option VsM.Lin)] Bool
      (match b (none true) ((some y) (match a (none false) ((some x) (VsM.Lin.le x y))))))
    (def VsM.Bound.add [a VsM.Bound, b VsM.Bound] VsM.Bound
      (VsM.Bound.mk (VsM.Lin.add (VsM.Bound.blocks a) (VsM.Bound.blocks b))
                    (VsM.optAdd (VsM.Bound.c15 a) (VsM.Bound.c15 b))
                    (VsM.optAdd (VsM.Bound.kept a) (VsM.Bound.kept b))
                    (VsM.optAdd (VsM.Bound.sigma a) (VsM.Bound.sigma b))))
    (def VsM.Bound.le [a VsM.Bound, b VsM.Bound] Bool
      (VsM.and (VsM.Lin.le (VsM.Bound.blocks a) (VsM.Bound.blocks b))
        (VsM.and (VsM.optLinLe (VsM.Bound.c15 a) (VsM.Bound.c15 b))
          (VsM.and (VsM.optLinLe (VsM.Bound.kept a) (VsM.Bound.kept b))
                   (VsM.optLinLe (VsM.Bound.sigma a) (VsM.Bound.sigma b))))))
    ;; a bound over the env a let extends: no coefficient on the let's own local, index 0 (R3: "a positive coefficient
    ;; on an atom that is not a parameter → no bound")
    (def VsM.Lin.under [l VsM.Lin] VsM.Lin (VsM.Lin.mk (VsM.Lin.c0 l) (List.cons (VsM.Q.mk 0 1) (VsM.Lin.coefs l))))
    (def VsM.optUnder [o (Option VsM.Lin)] (Option VsM.Lin)
      (match o (none (the (Option VsM.Lin) Option.none)) ((some l) (Option.some (VsM.Lin.under l)))))
    (def VsM.Bound.under [b VsM.Bound] VsM.Bound
      (VsM.Bound.mk (VsM.Lin.under (VsM.Bound.blocks b)) (VsM.optUnder (VsM.Bound.c15 b))
                    (VsM.optUnder (VsM.Bound.kept b)) (VsM.optUnder (VsM.Bound.sigma b))))
    ;; the resource judgment: unit 7's rules (U7 §2.4), one constructor per rule over the forms HasType types, each
    ;; with group 4's proof. sigma is absent in every rule until unit 7's step 9 gives σ's weights (U7: "unit 7 writes
    ;; none yet")
    (inductive VsM.HasCost [p VsM.Prog] :type (=> VsM.Ctx VsM.E VsM.Bound Prop)
      ;; R1: a literal or a local, C ≥ 0
      (lit [G VsM.Ctx] [v VsM.V] [b VsM.Bound] [hs (Eq (VsM.Bound.sigma b) (the (Option VsM.Lin) Option.none))]
           :to (VsM.HasCost p G (VsM.E.lit v) b))
      (loc [G VsM.Ctx] [i Nat] [b VsM.Bound] [hs (Eq (VsM.Bound.sigma b) (the (Option VsM.Lin) Option.none))]
           :to (VsM.HasCost p G (VsM.E.loc i) b))
      ;; R3: a let, C ≥ C(e1) + C(body), the body's bound with no coefficient on its own local
      (let1 [G VsM.Ctx] [e1 VsM.E] [body VsM.E] [t1 VsM.Ty] [o1 VsM.Own] [b1 VsM.Bound] [b2 VsM.Bound] [b VsM.Bound]
            [h1 (VsM.HasCost p G e1 b1)]
            [h2 (VsM.HasCost p (List.cons (Prod.mk t1 o1) G) body (VsM.Bound.under b2))]
            [hle (Eq (VsM.Bound.le (VsM.Bound.add b1 b2) b) true)]
            [hs (Eq (VsM.Bound.sigma b) (the (Option VsM.Lin) Option.none))]
            :to (VsM.HasCost p G (VsM.E.let1 e1 body) b))
      ;; R4: an if, C ≥ C(test) + C(then) and C ≥ C(test) + C(else)
      (if1 [G VsM.Ctx] [c VsM.E] [x VsM.E] [y VsM.E] [bc VsM.Bound] [bx VsM.Bound] [bw VsM.Bound] [b VsM.Bound]
           [hc (VsM.HasCost p G c bc)] [hx (VsM.HasCost p G x bx)] [hy (VsM.HasCost p G y bw)]
           [hlx (Eq (VsM.Bound.le (VsM.Bound.add bc bx) b) true)]
           [hly (Eq (VsM.Bound.le (VsM.Bound.add bc bw) b) true)]
           [hs (Eq (VsM.Bound.sigma b) (the (Option VsM.Lin) Option.none))]
           :to (VsM.HasCost p G (VsM.E.if1 c x y) b))
      ;; a do: R3 with nothing bound
      (seq2 [G VsM.Ctx] [x VsM.E] [y VsM.E] [bx VsM.Bound] [bw VsM.Bound] [b VsM.Bound]
            [hx (VsM.HasCost p G x bx)] [hy (VsM.HasCost p G y bw)]
            [hle (Eq (VsM.Bound.le (VsM.Bound.add bx bw) b) true)]
            [hs (Eq (VsM.Bound.sigma b) (the (Option VsM.Lin) Option.none))]
            :to (VsM.HasCost p G (VsM.E.seq2 x y) b))
      ;; R2: an op typed by OpTy2, a comparison of two longs: C ≥ A + C(a) + C(b), A = 0 (vs.cost.axioms: its answer is
      ;; a boolean, no block)
      (prim2 [G VsM.Ctx] [op VsM.Op] [x VsM.E] [y VsM.E] [ta VsM.Ty] [tb VsM.Ty] [t VsM.Ty] [r VsM.Row]
             [bx VsM.Bound] [bw VsM.Bound] [b VsM.Bound]
             [ho (VsM.OpTy2 op ta tb t r)] [hx (VsM.HasCost p G x bx)] [hy (VsM.HasCost p G y bw)]
             [hle (Eq (VsM.Bound.le (VsM.Bound.add bx bw) b) true)]
             [hs (Eq (VsM.Bound.sigma b) (the (Option VsM.Lin) Option.none))]
             :to (VsM.HasCost p G (VsM.E.prim op (VsM.Es.econs x (VsM.Es.econs y VsM.Es.enil))) b)))

    ;; ── group 5: capabilities ─────────────────────────────────────────────────────────────────────────────────
    (defrec VsM.memL [] (xss (List (List Nat))) [x (List Nat)] Bool
      (nil false)
      ((cons y t) (VsM.or (VsM.listEq y x) (rec t x))))
    (defrec VsM.allIn [] (xs (List (List Nat))) [ys (List (List Nat))] Bool
      (nil true)
      ((cons x t) (VsM.and (VsM.memL ys x) (rec t ys))))
    (defrec VsM.isPrefix [] (pre (List Nat)) [xs (List Nat)] Bool
      (nil true)
      ((cons a t) (match xs (nil false) ((cons b u) (VsM.and (Nat.beq a b) (rec t u))))))
    (def VsM.firstStr [args VsM.Ds] (Option (List Nat))
      (match args (dsnil Option.none) ((dscons d rest) (match d ((dstr x) (Option.some x)) (_ Option.none)))))
    ;; a constraint on a capability holds at a use of it: its path is under the prefix, its host is one of the hosts
    (def VsM.meets1 [c VsM.Constraint, cap (List Nat), args VsM.Ds] Bool
      (match c
        ((pathPrefix cap2 prefix)
         (if (VsM.listEq cap2 cap) (match (VsM.firstStr args) (none false) ((some x) (VsM.isPrefix prefix x))) true))
        ((hostIn cap2 hosts)
         (if (VsM.listEq cap2 cap) (match (VsM.firstStr args) (none false) ((some x) (VsM.memL hosts x))) true))))
    (defrec VsM.meetsAll [] (cs (List VsM.Constraint)) [cap (List Nat), args VsM.Ds] Bool
      (nil true)
      ((cons c t) (VsM.and (VsM.meets1 c cap args) (rec t cap args))))
    (def VsM.evWithin [g VsM.Grant, ev VsM.Ev] Bool
      (match ev
        ((host cap op args) (VsM.and (VsM.memL (VsM.Grant.caps g) cap) (VsM.meetsAll (VsM.Grant.constraints g) cap args)))
        ((evalIn ceiling) (VsM.allIn ceiling (VsM.Grant.caps g)))
        (_ true)))
    (defrec VsM.traceWithin [g VsM.Grant] (tr (List VsM.Ev)) [] Bool
      (nil true)
      ((cons ev t) (VsM.and (VsM.evWithin g ev) (rec t))))
    (def VsM.RowWithin [r VsM.Row, g VsM.Grant] Prop (Eq (VsM.allIn (VsM.Row.caps r) (VsM.Grant.caps g)) true))
    (def VsM.TraceWithin [g VsM.Grant, tr (List VsM.Ev)] Prop (Eq (VsM.traceWithin g tr) true))])

(def ^:private cache (atom nil))

(defn env
  "vs.vsm.model's environment with the judgments. Throws, naming the first declaration refused"
  []
  (or @cache
      (reset! cache
              (reduce (fn [env d]
                        (try (surf/run-decl env d {})
                             (catch :default e
                               (throw (ex-info (str "vs.vsm.typing: " (surf/decl-name d) ": " (ex-message e))
                                               {:decl (str (surf/decl-name d))})))))
                      (m/env) decls))))

(defn- e-form
  "the constructor of VsM.E a rule of HasType concludes about (its index after p and G)"
  [env ctor]
  (let [t (loop [t (:type (k/decl env ctor))] (if (= :pi (nth t 0)) (recur (nth t 3)) t))
        e (nth (k/app-args t) 2)
        f (k/app-fn e)]
    (when (= :const (nth f 0)) (nth f 1))))

(defn- conclusion-arg
  "the i-th argument of the conclusion of constructor ctor's type, when it is a constant applied to arguments"
  [env ctor i]
  (let [t (loop [t (:type (k/decl env ctor))] (if (= :pi (nth t 0)) (recur (nth t 3)) t))
        a (nth (k/app-args t) i)
        f (k/app-fn a)]
    (when (= :const (nth f 0)) (nth f 1))))

;; ── unit 1's rules, read against HasType (U6 §6 row 1, step 7) ──────────────────────────────────────────────────────

(def unit1-rules
  "unit 1's inference rules — vs.analyzer/ty-rules, U1 §2.7, handed to this unit as data (U6 §6 row 1) — in its order,
   each [id class [HasType constructors] why]. A rule unit 1 uses with no HasType constructor is a gap theorem 1 does not
   cover, so every one is classed here:
     :mirrored     HasType's constructors type every form the rule types
     :partial      they type some of them; why names the rest
     :gap          VsM has the form and HasType has no rule for it: theorem 1 says nothing of it yet
     :unmodelled   the translator refuses the form by name (§2.3 'Outside the model'), so no term of VsM is one
     :algorithmic  a step of inference (unification, splitting, an instance lookup, generalization), not a rule of the
                   declarative judgment: no constructor mirrors it, by design. ground-call and gen-ambiguous name
                   soundness obligations of this unit (U1 §2.7)
   vsm_typing_test holds the ids equal to the analyzer's, in order, so a rule unit 1 adds is red there until it is
   classed here"
  [["lit"           :partial     ["VsM.HasType.lit"]   "VsM.LitTy types nil (at nilOr t), long, double, boolean, char and keyword literals; string and regex literals have no LitTy constructor"]
   ["var-mono"      :partial     ["VsM.HasType.glob"]  "glob types a bound var at a type its value has in every heap: a scalar's own type, or any; a defn's value is a closure (vref), which ValTy types only at any until tfn has a value"]
   ["var-inst"      :partial     ["VsM.HasType.glob"]  "glob types a bound var at a type its value has in every heap: a scalar's own type, or any; an instance of a scheme over fns is a tfn, which has no value yet"]
   ["var-dynamic"   :mirrored    ["VsM.HasType.glob"]  "its conclusion is any, at which glob types every var the program binds (ValTy any is True); binding and set! of one are refused :dynamic-var"]
   ["var-unknown"   :mirrored    ["VsM.HasType.glob"]  "its conclusion is any, at which glob types every var the program binds; a name the program does not bind is stuck in VsM (unbound-var), no program VS compiles"]
   ["if"            :partial     ["VsM.HasType.if1"]   "if1 types both arms at one type: no join of two arm types, and no narrowing of the test's locals"]
   ["do"            :mirrored    ["VsM.HasType.seq2"]  "a do of n forms is nested seq2s"]
   ["let"           :mirrored    ["VsM.HasType.let1"]  "a let of n bindings is n nested let1s"]
   ["loop"          :partial     ["VsM.HasType.loop1"] "loop1 types a loop whose bindings and value are scalar (long, double, boolean, char, keyword) and whose body has no loop in it, in a row that does not throw; a nested loop, a loop over any other type and a loop that throws have no rule"]
   ["recur-throw"   :partial     ["VsM.HasType.throw1" "VsM.HasType.loop1"] "throw1 types a throw at any type where the row throws; recur1 is typed in a tail of a loop1 body (VsM.HasTypeB.recur: let, if and do tails), its arguments at the loop's binding types; a recur under an occurrence test (ifNil) has no rule"]
   ["fn"            :gap         []                    "lam has no rule"]
   ["call-arity"    :partial     ["VsM.HasType.prim2"] "a call of a fn value is app, which has no rule; prim2 types a core call of the long comparisons < <= > >= == (VsM.OpTy2) only"]
   ["call-var-head" :gap         []                    "app has no rule"]
   ["call-any-head" :gap         []                    "app has no rule"]
   ["get"           :gap         []                    "the op get has no VsM.OpTy2 rule"]
   ["eval"          :partial     ["VsM.HasType.evalf"] "evalf types (eval x) at any, which the model answers noclaim; (load-string s) is no evalf"]
   ["apply"         :gap         []                    "the op apply has no rule"]
   ["with-redefs"   :unmodelled  []                    "refused :dynamic-var"]
   ["protocol"      :unmodelled  []                    "refused :dispatch"]
   ["multimethod"   :unmodelled  []                    "refused :dispatch"]
   ["macro"         :unmodelled  []                    "a macro is taken apart before translation (macroexpand-1); its own definition is no term of VsM"]
   ["occ-nil"       :partial     ["VsM.HasType.ifNil"] "ifNil narrows a local tested by (if x a b): x of type nilOr t is t in a; the tests (nil? x), (some? x), (seq x) and (not t), and the else arm's narrowing, have no rule"]
   ["occ-split"     :algorithmic []                    "splits a type variable tested for nil"]
   ["unify-any"     :algorithmic []                    "unification"]
   ["unify-occurs"  :algorithmic []                    "unification"]
   ["unify-nil-or"  :algorithmic []                    "unification"]
   ["pred-fire"     :algorithmic []                    "an instance lookup"]
   ["none-in"       :algorithmic []                    "an instance lookup"]
   ["pred-improve"  :algorithmic []                    "two predicates equal but for their outputs have one output"]
   ["ground-call"   :algorithmic []                    "an obligation of this unit: a scheme variable no argument determined is typed :none"]
   ["gen-quantify"  :algorithmic []                    "generalization"]
   ["gen-ambiguous" :algorithmic []                    "an obligation of this unit: an ambiguous predicate's output is [:any :ambiguous]"]])

(defn unit1-counts
  "how many of unit 1's rules are in each class: {:rules n :mirrored m :partial p :gap g :unmodelled u :algorithmic a}"
  []
  (reduce (fn [acc [_ cls]] (update acc cls (fnil inc 0)))
          {:rules (count unit1-rules) :mirrored 0 :partial 0 :gap 0 :unmodelled 0 :algorithmic 0}
          unit1-rules))

(defn coverage
  "what the judgments have rules for: HasType's E constructors (out of VsM.E's) and ops (out of VsM.Op's), the
   rules of VsM.Rule with an instance in VsM.RuleApplies, and HasCost's rules. A theorem over a judgment with no
   rule holds of nothing, so it is counted here, never read as proved of anything"
  ([] (coverage (env)))
  ([env]
   (let [rules (k/ctors env "VsM.HasType")
         body-rules (k/ctors env "VsM.HasTypeB")
         forms (vec (distinct (concat (keep (fn [c] (e-form env c)) rules)
                                      (keep (fn [c] (conclusion-arg env c 3)) body-rules))))
         ops (vec (k/ctors env "VsM.OpTy2"))
         applies (vec (distinct (keep (fn [c] (conclusion-arg env c 2)) (k/ctors env "VsM.RuleApplies"))))]
     {:rules (count rules) :body-rules (count body-rules) :forms forms :e (count (k/ctors env "VsM.E"))
      :ops ops :op (count (k/ctors env "VsM.Op"))
      :rules-applying applies :rule (count (k/ctors env "VsM.Rule"))
      :cost-rules (count (k/ctors env "VsM.HasCost"))
      :unit1 (unit1-counts)})))

(defn coverage-line
  [c]
  (str "VSM-COVERAGE: hastype-rules " (:rules c) " hastypeb-rules " (:body-rules c)
       " e-forms " (count (:forms c)) "/" (:e c)
       " ops " (count (:ops c)) "/" (:op c)
       " rules-applying " (count (:rules-applying c)) "/" (:rule c)
       " hascost-rules " (:cost-rules c)
       (let [u (:unit1 c)]
         (str " unit1 mirrored " (:mirrored u) " partial " (:partial u) " gap " (:gap u)
              " unmodelled " (:unmodelled u) " algorithmic " (:algorithmic u) " of " (:rules u)))))

;; ── the analyzer's rewrites, handed to VsM.Rule (U6 §3 step 10, §6 row 5; written 2026-12-18, NOT BUILT, NOT TESTED) ──
;; The analyzer names each rewrite it performs in what it writes of a site: a pipeline's certificate names its laws
;; (U5 §2.8, vs.analyzer/pl-laws: the :laws of a description — (pipeline-explain FORM)'s data, a record's `pipeline`
;; line), and a typed entry is a record's `typed` / `typed-call` line (U2). The model names its rewrites as VsM.Rule's
;; constructors, and the two sets of names are not the same names (§6 row 5 says they are). rule-table is the one
;; place the first is read as the second. check-rewrites hands every rewrite of a description to the model under that
;; name and says what the model holds of it — today only whether the rule has an instance in VsM.RuleApplies, which
;; is all VsM.rewrite_sound is over. It does NOT check that a site is an instance of its rule: that takes the site's
;; form as a VsM.E and a term of VsM.RuleApplies for it, and no document says how the analyzer writes either (§3's
;; 2026-12-18 entry, step 10, reason 1). So no verdict here reads "sound".

(def rule-table
  "THE ONE TABLE: the analyzer's rewrite names read as the model's rule names. A row is [analyzer name, VsM.Rule
   constructor or nil]; nil: no VsM.Rule constructor names the rewrite. An analyzer name is a law's name without its
   `law/` namespace (vs.analyzer/pl-law), or a record line's first word. A name missing here reads as nil.
   Six of the eight constructors have no statement in the model (VsM.applyRule leaves their forms as written), so a row
   that names one of them names it by what the constructor is called, nothing more."
  [;; VsM.Rule.unbox — unit 2's typed entry: a definition's unboxed entry, and a call of one
   ["typed" "VsM.Rule.unbox"]
   ["typed-call" "VsM.Rule.unbox"]
   ;; VsM.Rule.neverBuild — PLAN §5, a collection built only to be counted is never built: F1's count sink
   ["sink-count" "VsM.Rule.neverBuild"]
   ;; VsM.Rule.reuse — PLAN §4, an owned value updated in place: the sink's builder no one else holds
   ["owned-sink" "VsM.Rule.reuse"]
   ;; VsM.Rule.fuseMapMap — a map stage fused with the step after it (the model's one rule that names a map stage)
   ["reduce-map" "VsM.Rule.fuseMapMap"]
   ["reduce-map-indexed" "VsM.Rule.fuseMapMap"]
   ;; VsM.Rule.fuseMapFilter — a stage that drops elements fused with the step after it (the one that names a filter)
   ["reduce-filter" "VsM.Rule.fuseMapFilter"]
   ["reduce-remove" "VsM.Rule.fuseMapFilter"]
   ["reduce-keep" "VsM.Rule.fuseMapFilter"]
   ;; VsM.Rule.fuseCat — a stage that answers a collection an element, concatenated into the step after it
   ["reduce-mapcat" "VsM.Rule.fuseCat"]
   ;; VsM.Rule.fuseTake — a stage that ends the reduction early
   ["reduce-take" "VsM.Rule.fuseTake"]
   ["reduce-take-while" "VsM.Rule.fuseTake"]
   ["reduce-take-nth" "VsM.Rule.fuseTake"]
   ;; VsM.Rule.intoSink — (into T xf c) written as the reduce into T's transient
   ["into-transient" "VsM.Rule.intoSink"]
   ;; no VsM.Rule constructor: the reduce written as a loop over the source's cursor
   ["cursor" nil]
   ;; no VsM.Rule constructor: a macro's expansion, (->> x f…)
   ["thread-last" nil]
   ;; no VsM.Rule constructor: transduce, comp of transducers and eduction / sequence unfolded to their reduce
   ["transduce" nil]
   ["xf-comp" nil]
   ["view-reduce" nil]
   ;; no VsM.Rule constructor: a fn literal applied is its let
   ["beta" nil]
   ;; no VsM.Rule constructor: a tail (reduced e) is the loop's exit
   ["reduced-tag" nil]
   ;; no VsM.Rule constructor: a builder's initial capacity
   ["prealloc" nil]
   ;; no VsM.Rule constructor: a map entry never made, its key and value read in place
   ["entry-elide" nil]
   ;; no VsM.Rule constructor: F1's first / some / every? sinks and the two-argument reduce
   ["sink-first" nil]
   ["sink-some" nil]
   ["sink-every" nil]
   ["reduce2" nil]
   ;; no VsM.Rule constructor: two pipelines read as one (an owned sink read once; a let-bound chain read once)
   ["sink-source" nil]
   ["let-chain" nil]])

(defn- rewrite-name
  "an analyzer rewrite name as rule-table spells it: a law keyword's name (:law/cursor → \"cursor\"), the text after a
   written `:law/`, any other text as it is"
  [nm]
  (cond
    (keyword? nm) (name nm)
    (and (string? nm) (> (count nm) 5) (= ":law/" (subs nm 0 5))) (subs nm 5)
    :else (str nm)))

(defn rule-of
  "the VsM.Rule constructor the analyzer's rewrite name nm is read as (rule-table), or nil"
  [nm]
  (let [s (rewrite-name nm)]
    (some (fn [row] (when (= s (nth row 0)) (nth row 1))) rule-table)))

(defn- rule-facts
  "what the model holds of its rules: {:rules #{VsM.Rule's constructors} :applying #{those with an instance in
   VsM.RuleApplies}}"
  [env]
  {:rules (set (k/ctors env "VsM.Rule"))
   :applying (set (keep (fn [c] (conclusion-arg env c 2)) (k/ctors env "VsM.RuleApplies")))})

(defn- rewrite-verdict
  "one analyzer rewrite under the model's name for it: {:name <as rule-table spells it> :rule <constructor or nil>
   :verdict v}, v one of
     :unmodelled          no VsM.Rule constructor is named for it
     :no-such-rule        rule-table names a constructor VsM.Rule does not have (the table is stale)
     :no-instance         its rule has no constructor in VsM.RuleApplies: VsM.rewrite_sound says nothing of it
     :instance-unchecked  its rule has one; whether this site is an instance of it is not checked here"
  [facts nm]
  (let [r (rule-of nm)]
    {:name (rewrite-name nm)
     :rule r
     :verdict (cond (nil? r) :unmodelled
                    (not (contains? (:rules facts) r)) :no-such-rule
                    (contains? (:applying facts) r) :instance-unchecked
                    :else :no-instance)}))

(defn description-rewrites
  "the rewrites one pipeline description names, in the order the planner applied them: its :laws' names (U5 §2.8). A
   refused candidate has no :laws and names none"
  [d]
  (mapv (fn [law] (nth law 0)) (or (:laws d) [])))

(defn check-rewrites
  "THE HOOK (§3 step 10): every rewrite of xs — a pipeline description (a map: its :laws) or one rewrite name — handed
   to the model under the model's rule name → {:rewrites n :instance-unchecked a :no-instance b :unmodelled c
   :no-such-rule d :rows [{:name :rule :verdict} …]}, the rows in the order given"
  ([xs] (check-rewrites (env) xs))
  ([env xs]
   (let [facts (rule-facts env)
         names (vec (mapcat (fn [x] (if (map? x) (description-rewrites x) [x])) xs))
         rows (mapv (fn [nm] (rewrite-verdict facts nm)) names)
         n-of (fn [v] (count (filter (fn [r] (= v (:verdict r))) rows)))]
     {:rewrites (count rows)
      :instance-unchecked (n-of :instance-unchecked)
      :no-instance (n-of :no-instance)
      :unmodelled (n-of :unmodelled)
      :no-such-rule (n-of :no-such-rule)
      :rows rows})))

(defn rewrites-line
  "check-rewrites' one line"
  [c]
  (str "VSM-REWRITES: rewrites " (:rewrites c) " instance-unchecked " (:instance-unchecked c)
       " no-instance " (:no-instance c) " unmodelled " (:unmodelled c) " no-such-rule " (:no-such-rule c)))
