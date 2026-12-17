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
            [vs.vsm.surface :as surf]
            [vs.vsm.tactic :as tac]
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
  (is (= {:rules 32 :mirrored 4 :partial 9 :gap 5 :unmodelled 4 :algorithmic 10} (typing/unit1-counts)))
  (is (= (typing/unit1-counts) (:unit1 (typing/coverage)))))

;; the program binds "x" to the long 3 and "f" to a block: glob types "x" at long, and both at any
(def ^:private glob-decls
  '[(def t.P [] VsM.Prog
      (VsM.Prog.mk List.nil (List.cons (Prod.mk "x" (VsM.V.vlong (Int.ofNat 3)))
                                       (List.cons (Prod.mk "f" (VsM.V.vref 7)) List.nil))))
    (def t.R [] VsM.Row (VsM.Row.mk false false false false false false List.nil))
    (theorem t.globLong [] (VsM.HasType t.P List.nil (VsM.E.glob "x") VsM.Ty.tlong t.R)
      (have hn (Eq (VsM.varAt (VsM.Prog.vars t.P) "x") (Option.some (VsM.V.vlong (Int.ofNat 3)))) (rfl))
      (have hv (forall [H VsM.Heap] (VsM.ValTy H (VsM.V.vlong (Int.ofNat 3)) VsM.Ty.tlong))
        (intro H) (exists (Int.ofNat 3)) (rfl))
      (exact (explicit VsM.HasType.glob t.P List.nil "x" (VsM.V.vlong (Int.ofNat 3)) VsM.Ty.tlong t.R hn hv)))
    (theorem t.globAny [] (VsM.HasType t.P List.nil (VsM.E.glob "f") VsM.Ty.any t.R)
      (have hn (Eq (VsM.varAt (VsM.Prog.vars t.P) "f") (Option.some (VsM.V.vref 7))) (rfl))
      (have hv (forall [H VsM.Heap] (VsM.ValTy H (VsM.V.vref 7) VsM.Ty.any)) (intro H) (exact True.intro))
      (exact (explicit VsM.HasType.glob t.P List.nil "f" (VsM.V.vref 7) VsM.Ty.any t.R hn hv)))])

(deftest a-var-the-program-binds-is-typed-by-glob
  (let [env (surf/run-decls (typing/env) glob-decls {:handlers tac/handlers :open ["VsM"]})]
    (doseq [nm ["t.globLong" "t.globAny"]]
      (testing nm
        (is (some? (k/decl env nm)))
        (is (empty? (k/axioms-of env nm)))))))

;; a throw of a keyword typed at long, where the row throws; an eval typed at any
(def ^:private throw-eval-decls
  '[(def t.Rt [] VsM.Row (VsM.Row.mk false false false true false false List.nil))
    (theorem t.throwLong [] (VsM.HasType t.P List.nil (VsM.E.throw1 (VsM.E.lit (VsM.V.vkw "e"))) VsM.Ty.tlong t.Rt)
      (have hl (VsM.HasType t.P List.nil (VsM.E.lit (VsM.V.vkw "e")) VsM.Ty.tkeyword t.Rt)
        (exact (explicit VsM.HasType.lit t.P List.nil (VsM.V.vkw "e") VsM.Ty.tkeyword t.Rt (VsM.LitTy.kw "e"))))
      (have hth (Eq (VsM.Row.throws t.Rt) true) (rfl))
      (exact (explicit VsM.HasType.throw1 t.P List.nil (VsM.E.lit (VsM.V.vkw "e")) VsM.Ty.tkeyword VsM.Ty.tlong t.Rt
                       hl hth)))
    (theorem t.evalAny [] (VsM.HasType t.P List.nil (VsM.E.evalf (VsM.E.loc 0)) VsM.Ty.any t.R)
      (exact (explicit VsM.HasType.evalf t.P List.nil (VsM.E.loc 0) t.R)))])

(deftest a-throw-and-an-eval-are-typed
  (let [env (surf/run-decls (typing/env) (into glob-decls throw-eval-decls) {:handlers tac/handlers :open ["VsM"]})]
    (doseq [nm ["t.throwLong" "t.evalAny"]]
      (testing nm
        (is (some? (k/decl env nm)))
        (is (empty? (k/axioms-of env nm)))))))

;; a nil literal at nilOr long; (if x x 0) on a local x of type nilOr long, at long (x narrowed in the then arm)
(def ^:private nil-decls
  '[(def t.G1 [] VsM.Ctx (List.cons (Prod.mk (VsM.Ty.nilOr VsM.Ty.tlong) VsM.Own.owned) List.nil))
    (theorem t.nilLit [] (VsM.HasType t.P List.nil (VsM.E.lit VsM.V.vnil) (VsM.Ty.nilOr VsM.Ty.tlong) t.R)
      (exact (explicit VsM.HasType.lit t.P List.nil VsM.V.vnil (VsM.Ty.nilOr VsM.Ty.tlong) t.R
                       (VsM.LitTy.vnil VsM.Ty.tlong))))
    (theorem t.ifNil [] (VsM.HasType t.P t.G1 (VsM.E.if1 (VsM.E.loc 0) (VsM.E.loc 0) (VsM.E.lit (VsM.V.vlong (Int.ofNat 0))))
                                     VsM.Ty.tlong t.R)
      (have hi (Eq (explicit VsM.nth (Prod VsM.Ty VsM.Own) t.G1 0)
                   (Option.some (Prod.mk (VsM.Ty.nilOr VsM.Ty.tlong) VsM.Own.owned)))
        (rfl))
      (have hn (Eq (explicit VsM.nth (Prod VsM.Ty VsM.Own) (VsM.ctxSet t.G1 0 (Prod.mk VsM.Ty.tlong VsM.Own.owned)) 0)
                   (Option.some (Prod.mk VsM.Ty.tlong VsM.Own.owned)))
        (rfl))
      (have ha (VsM.HasType t.P (VsM.ctxSet t.G1 0 (Prod.mk VsM.Ty.tlong VsM.Own.owned)) (VsM.E.loc 0) VsM.Ty.tlong t.R)
        (exact (explicit VsM.HasType.loc t.P (VsM.ctxSet t.G1 0 (Prod.mk VsM.Ty.tlong VsM.Own.owned)) 0 VsM.Ty.tlong
                         VsM.Own.owned t.R hn)))
      (have hb (VsM.HasType t.P t.G1 (VsM.E.lit (VsM.V.vlong (Int.ofNat 0))) VsM.Ty.tlong t.R)
        (exact (explicit VsM.HasType.lit t.P t.G1 (VsM.V.vlong (Int.ofNat 0)) VsM.Ty.tlong t.R
                         (VsM.LitTy.long (Int.ofNat 0)))))
      (exact (explicit VsM.HasType.ifNil t.P t.G1 0 VsM.Ty.tlong VsM.Own.owned (VsM.E.loc 0)
                       (VsM.E.lit (VsM.V.vlong (Int.ofNat 0))) VsM.Ty.tlong t.R hi ha hb)))])

(deftest a-nil-literal-and-a-narrowed-local-are-typed
  (let [env (surf/run-decls (typing/env) (into glob-decls nil-decls) {:handlers tac/handlers :open ["VsM"]})]
    (doseq [nm ["t.nilLit" "t.ifNil"]]
      (testing nm
        (is (some? (k/decl env nm)))
        (is (empty? (k/axioms-of env nm)))))))

;; (loop [i 0] (if (< i 3) (recur 5) i)) at long: a loop over a long; its body an if whose test has no loop, whose then
;; arm recurs at the binding's type and whose else arm is the binding
(def ^:private loop-decls
  '[(def t.G2 [] VsM.Ctx (List.cons (Prod.mk VsM.Ty.tlong VsM.Own.borrowed) List.nil))
    (def t.Ts [] (List VsM.Ty) (List.cons VsM.Ty.tlong List.nil))
    (def t.three [] VsM.E (VsM.E.lit (VsM.V.vlong (Int.ofNat 3))))
    (def t.test [] VsM.E (VsM.E.prim VsM.Op.lt (VsM.Es.econs (VsM.E.loc 0) (VsM.Es.econs t.three VsM.Es.enil))))
    (def t.five [] VsM.Es (VsM.Es.econs (VsM.E.lit (VsM.V.vlong (Int.ofNat 5))) VsM.Es.enil))
    (def t.zero [] VsM.Es (VsM.Es.econs (VsM.E.lit (VsM.V.vlong (Int.ofNat 0))) VsM.Es.enil))
    (def t.body [] VsM.E (VsM.E.if1 t.test (VsM.E.recur1 t.five) (VsM.E.loc 0)))
    (theorem t.loop [] (VsM.HasType t.P List.nil (VsM.E.loop1 t.zero t.body) VsM.Ty.tlong t.R)
      (have hl0 (Eq (explicit VsM.nth (Prod VsM.Ty VsM.Own) t.G2 0) (Option.some (Prod.mk VsM.Ty.tlong VsM.Own.borrowed)))
        (rfl))
      (have hx (VsM.HasType t.P t.G2 (VsM.E.loc 0) VsM.Ty.tlong t.R)
        (exact (explicit VsM.HasType.loc t.P t.G2 0 VsM.Ty.tlong VsM.Own.borrowed t.R hl0)))
      (have h3 (VsM.HasType t.P t.G2 t.three VsM.Ty.tlong t.R)
        (exact (explicit VsM.HasType.lit t.P t.G2 (VsM.V.vlong (Int.ofNat 3)) VsM.Ty.tlong t.R
                         (VsM.LitTy.long (Int.ofNat 3)))))
      (have hc (VsM.HasType t.P t.G2 t.test VsM.Ty.tboolean t.R)
        (exact (explicit VsM.HasType.prim2 t.P t.G2 VsM.Op.lt (VsM.E.loc 0) t.three VsM.Ty.tlong VsM.Ty.tlong
                         VsM.Ty.tboolean t.R (VsM.OpTy2.lt t.R) hx h3)))
      (have h5 (VsM.HasTypes t.P t.G2 t.five t.Ts t.R)
        (exact (explicit VsM.HasTypes.econs t.P t.G2 (VsM.E.lit (VsM.V.vlong (Int.ofNat 5))) VsM.Es.enil VsM.Ty.tlong
                         (the (List VsM.Ty) List.nil) t.R
                         (explicit VsM.HasType.lit t.P t.G2 (VsM.V.vlong (Int.ofNat 5)) VsM.Ty.tlong t.R
                                   (VsM.LitTy.long (Int.ofNat 5)))
                         (explicit VsM.HasTypes.enil t.P t.G2 t.R))))
      (have hn5 (Eq (VsM.noLoops t.five) true) (rfl))
      (have hr (VsM.HasTypeB t.P t.G2 t.Ts (VsM.E.recur1 t.five) VsM.Ty.tlong t.R)
        (exact (explicit VsM.HasTypeB.recur t.P t.G2 t.Ts t.five VsM.Ty.tlong t.R h5 hn5)))
      (have hnx (Eq (VsM.noLoop (VsM.E.loc 0)) true) (rfl))
      (have he (VsM.HasTypeB t.P t.G2 t.Ts (VsM.E.loc 0) VsM.Ty.tlong t.R)
        (exact (explicit VsM.HasTypeB.embed t.P t.G2 t.Ts (VsM.E.loc 0) VsM.Ty.tlong t.R hx hnx)))
      (have hnc (Eq (VsM.noLoop t.test) true) (rfl))
      (have hb (VsM.HasTypeB t.P t.G2 t.Ts t.body VsM.Ty.tlong t.R)
        (exact (explicit VsM.HasTypeB.if1 t.P t.G2 t.Ts t.test (VsM.E.recur1 t.five) (VsM.E.loc 0) VsM.Ty.tboolean
                         VsM.Ty.tlong t.R hc hnc hr he)))
      (have h0 (VsM.HasTypes t.P List.nil t.zero t.Ts t.R)
        (exact (explicit VsM.HasTypes.econs t.P List.nil (VsM.E.lit (VsM.V.vlong (Int.ofNat 0))) VsM.Es.enil VsM.Ty.tlong
                         (the (List VsM.Ty) List.nil) t.R
                         (explicit VsM.HasType.lit t.P List.nil (VsM.V.vlong (Int.ofNat 0)) VsM.Ty.tlong t.R
                                   (VsM.LitTy.long (Int.ofNat 0)))
                         (explicit VsM.HasTypes.enil t.P List.nil t.R))))
      (have hs (Eq (VsM.allScalar t.Ts) true) (rfl))
      (have ht (Eq (VsM.Ty.scalar VsM.Ty.tlong) true) (rfl))
      (have hth (Eq (VsM.Row.throws t.R) false) (rfl))
      (exact (explicit VsM.HasType.loop1 t.P List.nil t.zero t.body t.Ts VsM.Ty.tlong t.R h0 hb hs ht hth)))])

(deftest a-loop-over-a-long-is-typed
  (let [env (surf/run-decls (typing/env) (into glob-decls loop-decls) {:handlers tac/handlers :open ["VsM"]})]
    (is (some? (k/decl env "t.loop")))
    (is (empty? (k/axioms-of env "t.loop")))))
