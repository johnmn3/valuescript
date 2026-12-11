;; vs-test-timeout: 300
;; gaps: TS-U6.12
(ns vsm-kernel-test
  "U6 step 1 (docs/type-system/U6-vsm-model.md §2.2): the proof checker, a small kernel for a subset of the Calculus of
   Inductive Constructions, in .vs (vs.vsm.kernel), with its prelude (vs.vsm.prelude) declared under Lean's own names
   so that the Lean 4 re-check (vs recheck) checks the same terms. It is the trust base: everything above it (surface,
   tactics, runner, translator) is checked by it or tested against it. A theorem is proved exactly when axioms-of is
   empty; (admit) closes a goal with Lean's sorryAx and is reported. NEGATIVE: a checker that cannot refuse is no
   checker, so each refusal below has its own deftest. Red today: src/vs/vsm/ does not exist."
  (:require [clojure.test :refer [deftest is]]
            [vs.vsm.kernel :as k]
            [vs.vsm.prelude :as pre]))

;; terms (§2.2): [:bvar i] [:sort l] [:const name levels] [:app f a] [:lam n T b bi] [:pi n T b bi] [:let n T v b] [:nat n]
(def zero [:zero])
(def prop [:sort zero])
(def type0 [:sort [:succ zero]])
(def nat [:const "Nat" []])
(defn- app* [f & as] (reduce (fn [acc a] [:app acc a]) f as))
(defn- eq-nat [a b] (app* [:const "Eq" [[:succ zero]]] nat a b))
(defn- refl-nat [a] (app* [:const "Eq.refl" [[:succ zero]]] nat a))
(defn- added [env decl] (:env (k/add-decl env decl)))
(defn- refused [env decl] (get-in (k/add-decl env decl) [:error :reason]))

(deftest the-prelude-is-checked
  ;; each name with its count of universe parameters, as Lean 4 declares it (List.rec.{u_1, u}, Eq.rec.{u, u_1}, …)
  (let [env (pre/env)
        ps [[:param "u"] [:param "v"]]]
    (doseq [[n lv] {"Nat" 0 "Nat.zero" 0 "Nat.succ" 0 "Nat.rec" 1 "Bool" 0 "List" 1 "List.rec" 2 "Option" 1 "Prod" 2
                    "Eq" 1 "Eq.refl" 1 "Eq.rec" 2 "True" 0 "False" 0 "And" 0 "Or" 0 "Not" 0 "Iff" 0 "Exists" 1
                    "Int" 0}]
      (is (some? (k/infer env [:const n (vec (take lv ps))])) n))
    (is (every? empty? (map #(k/axioms-of env %) ["Nat.rec" "Eq.rec" "And" "Exists"])) "the prelude declares no axiom")))

(deftest identity-has-its-pi-type
  (let [env (pre/env)
        id [:lam "x" nat [:bvar 0] :default]]
    (is (k/defeq? env [:pi "x" nat nat :default] (k/infer env id)))))

(deftest beta-delta-iota-are-definitional
  (let [env (added (pre/env) {:kind :def :name "two" :levels [] :type nat :value [:nat 2]})]
    ;; beta
    (is (k/defeq? env (app* [:lam "x" nat [:bvar 0] :default] [:nat 3]) [:nat 3]))
    ;; delta
    (is (k/defeq? env [:const "two" []] [:nat 2]))
    ;; iota: Nat.succ applied to a literal is the next literal
    (is (k/defeq? env (app* [:const "Nat.succ" []] [:const "two" []]) [:nat 3]))))

(deftest nat-literals-reduce
  ;; the Nat literal extension Lean's kernel has, so a fuel or a count never unfolds in unary
  (let [env (pre/env)]
    (is (k/defeq? env (app* [:const "Nat.add" []] [:nat 1000000] [:nat 1]) [:nat 1000001]))
    (is (k/defeq? env (app* [:const "Nat.mul" []] [:nat 65536] [:nat 65536]) [:nat 4294967296]))))

(deftest the-nat-recursor-is-generated
  ;; the kernel generates Nat.rec (Lean's rules), it is not declared by hand; its type names the motive
  (let [t (k/infer (pre/env) [:const "Nat.rec" [[:param "u"]]])]
    (is (= :pi (first t)))
    (is (= "motive" (second t)))))

(deftest a-proof-of-1-plus-1-is-2-by-rfl
  (let [stmt (eq-nat (app* [:const "Nat.add" []] [:nat 1] [:nat 1]) [:nat 2])
        r (k/add-decl (pre/env) {:kind :theorem :name "one_plus_one" :levels [] :type stmt :value (refl-nat [:nat 2])})]
    (is (nil? (:error r)))
    (is (empty? (k/axioms-of (:env r) "one_plus_one")) "proved: no axiom")))

(deftest admit-is-reported-as-sorryax
  ;; an unproved theorem is visible: axioms-of names sorryAx (Lean's name, so a Lean export shows it too)
  ;; the axiom is what the tactic (admit) adds, with Lean's type: sorryAx.{u} (α : Sort u) (synthetic : Bool) : α
  (let [env (added (pre/env) {:kind :axiom :name "sorryAx" :levels ["u"]
                              :type [:pi "α" [:sort [:param "u"]] [:pi "synthetic" [:const "Bool" []] [:bvar 1] :default]
                                     :default]})
        stmt (eq-nat [:nat 1] [:nat 2])
        sorry (app* [:const "sorryAx" [zero]] stmt [:const "Bool.false" []])
        env2 (added env {:kind :theorem :name "bogus" :levels [] :type stmt :value sorry})]
    (is (some? env2))
    (is (contains? (k/axioms-of env2 "bogus") "sorryAx"))))

;; ── NEGATIVE: the checker refuses
(deftest an-ill-typed-application-is-refused
  (is (some? (refused (pre/env) {:kind :def :name "bad" :levels [] :type nat
                                 :value (app* [:const "Nat.succ" []] [:const "Bool.true" []])}))))

(deftest a-non-positive-inductive-is-refused
  ;; inductive Bad | mk : (Bad → Nat) → Bad
  (is (= :not-positive
         (refused (pre/env) {:kind :inductive :levels [] :params 0
                             :types [{:name "Bad" :type type0
                                      :ctors [{:name "Bad.mk"
                                               :type [:pi "f" [:pi "b" [:const "Bad" []] nat :default]
                                                      [:const "Bad" []] :default]}]}]}))))

(deftest a-nested-inductive-is-refused
  ;; inductive T | node : List T → T — nested: VsM writes a mutual Es beside E instead (§2.3)
  (is (= :nested-inductive
         (refused (pre/env) {:kind :inductive :levels [] :params 0
                             :types [{:name "T" :type type0
                                      :ctors [{:name "T.node"
                                               :type [:pi "xs" (app* [:const "List" [[:succ zero]]] [:const "T" []])
                                                      [:const "T" []] :default]}]}]}))))

(deftest a-theorem-whose-proof-has-another-type-is-refused
  (is (some? (refused (pre/env) {:kind :theorem :name "wrong" :levels []
                                 :type (eq-nat [:nat 1] [:nat 2]) :value (refl-nat [:nat 1])}))))

(deftest large-elimination-from-prop-is-refused
  ;; Or.rec may not eliminate into Type: the generated recursor has no universe parameter for its motive (Prop only),
  ;; so instantiating it at a universe is refused
  (let [env (pre/env)]
    (is (some? (k/infer env [:const "Or.rec" []])))
    (is (thrown? Exception (k/infer env [:const "Or.rec" [[:succ zero]]])))))

(deftest a-universe-inconsistency-is-refused
  ;; Type : Type is refused
  (is (some? (refused (pre/env) {:kind :def :name "girard" :levels [] :type type0 :value type0}))))
