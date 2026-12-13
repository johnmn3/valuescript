;; vs-test-timeout: 300
(ns vsm-kernel-lean-test
  "vs.vsm.kernel beside Lean 4's kernel, rule by rule (docs/type-system/U6-vsm-model.md §2.2): what vsm_kernel_test.vs
   does not pin. The recursor the kernel GENERATES is the one Lean generates — its universe names, its K flag and its
   type, restated here by hand in de Bruijn terms — since `vs recheck` has Lean compare each exported recursor with its
   own. The conversion rules the proofs lean on: iota over List and over a mutual block, K for Eq, proof irrelevance,
   eta, zeta, the literal extension against its own recursor definitions. NEGATIVE: each refusal by its reason."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.vsm.kernel :as k]
            [vs.vsm.prelude :as pre]))

(def zero [:zero])
(def one [:succ zero])
(def u [:param "u"])
(def u1 [:param "u_1"])
(def prop [:sort zero])
(def type0 [:sort one])
(def nat [:const "Nat" []])
(def succ [:const "Nat.succ" []])
(defn- app* [f & as] (reduce (fn [acc a] [:app acc a]) f as))
(defn- pi [n t b] [:pi n t b :default])
(defn- lam [n t b] [:lam n t b :default])
(defn- b [i] [:bvar i])
(defn- eq-nat [x y] (app* [:const "Eq" [one]] nat x y))
(defn- added [env decl] (let [r (k/add-decl env decl)] (when (:error r) (throw (ex-info (pr-str (:error r)) {}))) (:env r)))
(defn- refused [env decl] (get-in (k/add-decl env decl) [:error :reason]))
(defn- add [x y] (app* [:const "Nat.add" []] x y))

;; ── the generated recursors are Lean's
(deftest recursors-carry-leans-universe-names-and-k
  (let [env (pre/env)]
    (is (= ["u"] (:levels (k/decl env "Nat.rec"))))
    (is (= ["u_1" "u"] (:levels (k/decl env "List.rec"))) "List.rec.{u_1, u}")
    (is (= ["u" "u_1"] (:levels (k/decl env "Eq.rec"))) "Eq.rec.{u, u_1}")
    (is (= ["u_1" "u" "v"] (:levels (k/decl env "Prod.rec"))))
    (is (= [] (:levels (k/decl env "Or.rec"))) "Or eliminates into Prop alone")
    (is (= ["u"] (:levels (k/decl env "Exists.rec"))) "Exists.rec.{u}: Exists's own u, no motive universe")
    (is (= ["u"] (:levels (k/decl env "And.rec"))) "And's fields are proofs: it eliminates into any Sort")
    (is (true? (:k (k/decl env "Eq.rec"))))
    (is (true? (:k (k/decl env "True.rec"))))
    (is (false? (:k (k/decl env "And.rec"))))
    (is (false? (:k (k/decl env "False.rec"))))
    (is (false? (:k (k/decl env "Nat.rec"))))))

(deftest nat-rec-has-leans-type
  ;; {motive : Nat → Sort u} → motive Nat.zero → ((n : Nat) → motive n → motive (Nat.succ n)) → (t : Nat) → motive t
  (let [mine (pi "motive" (pi "t" nat [:sort u])
                 (pi "zero" (app* (b 0) [:const "Nat.zero" []])
                     (pi "succ" (pi "n" nat (pi "n_ih" (app* (b 2) (b 0)) (app* (b 3) (app* succ (b 1)))))
                         (pi "t" nat (app* (b 3) (b 0))))))]
    (is (k/aeq? mine (k/infer (pre/env) [:const "Nat.rec" [u]])))))

(deftest eq-rec-has-leans-type
  ;; {α : Sort u_1} → {a : α} → {motive : (b : α) → a = b → Sort u} → motive a (Eq.refl a) → {b : α} → (t : a = b) → motive b t
  (let [eq (fn [al x y] (app* [:const "Eq" [u1]] al x y))
        mine (pi "α" [:sort u1]
                 (pi "a" (b 0)
                     (pi "motive" (pi "b" (b 1) (pi "t" (eq (b 2) (b 1) (b 0)) [:sort u]))
                         (pi "refl" (app* (b 0) (b 1) (app* [:const "Eq.refl" [u1]] (b 2) (b 1)))
                             (pi "b" (b 3)
                                 (pi "t" (eq (b 4) (b 3) (b 0))
                                     (app* (b 3) (b 1) (b 0))))))))]
    (is (k/aeq? mine (k/infer (pre/env) [:const "Eq.rec" [u u1]])))))

;; ── an indexed family, a reflexive type, a mutual block, Acc's large elimination
(def vec-decl
  ;; inductive Vec (α : Type u) : Nat → Type u | nil : Vec α 0 | cons : {n : Nat} → α → Vec α n → Vec α (n + 1)
  (let [V (fn [al n] (app* [:const "Vec" [u]] al n))
        ty-u [:sort [:succ u]]]
    {:kind :inductive :levels ["u"] :params 1
     :types [{:name "Vec" :type (pi "α" ty-u (pi "n" nat ty-u))
              :ctors [{:name "Vec.nil" :type (pi "α" ty-u (V (b 0) [:const "Nat.zero" []]))}
                      {:name "Vec.cons"
                       :type (pi "α" ty-u (pi "n" nat (pi "head" (b 1) (pi "tail" (V (b 2) (b 1))
                                                                             (V (b 3) (app* succ (b 2)))))))}]}]}))

(deftest an-indexed-family-has-leans-recursor
  (let [env (added (pre/env) vec-decl)
        V (fn [al n] (app* [:const "Vec" [u]] al n))
        mine (pi "α" [:sort [:succ u]]
                 (pi "motive" (pi "a" nat (pi "t" (V (b 1) (b 0)) [:sort u1]))
                     (pi "nil" (app* (b 0) [:const "Nat.zero" []] (app* [:const "Vec.nil" [u]] (b 1)))
                         (pi "cons" (pi "n" nat
                                        (pi "head" (b 3)
                                            (pi "tail" (V (b 4) (b 1))
                                                (pi "tail_ih" (app* (b 4) (b 2) (b 0))
                                                    (app* (b 5) (app* succ (b 3))
                                                          (app* [:const "Vec.cons" [u]] (b 6) (b 3) (b 2) (b 1)))))))
                             (pi "a" nat
                                 (pi "t" (V (b 4) (b 0))
                                     (app* (b 4) (b 1) (b 0))))))))]
    (is (= ["u_1" "u"] (:levels (k/decl env "Vec.rec"))))
    (is (k/aeq? mine (k/infer env [:const "Vec.rec" [u1 u]])))))

(def tree-decl
  ;; mutual: Tree | node : Forest → Tree; Forest | nil | cons : Tree → Forest → Forest
  (let [T [:const "Tree" []] F [:const "Forest" []]]
    {:kind :inductive :levels [] :params 0
     :types [{:name "Tree" :type type0 :ctors [{:name "Tree.node" :type (pi "children" F T)}]}
             {:name "Forest" :type type0
              :ctors [{:name "Forest.nil" :type F}
                      {:name "Forest.cons" :type (pi "head" T (pi "tail" F F))}]}]}))

(deftest a-mutual-block-recurses-through-both-types
  (let [env (added (pre/env) tree-decl)
        T [:const "Tree" []] F [:const "Forest" []]
        node (fn [f] (app* [:const "Tree.node" []] f))
        fnil [:const "Forest.nil" []]
        fcons (fn [t f] (app* [:const "Forest.cons" []] t f))
        ;; the number of nodes, by Tree.rec with two motives
        size (fn [t] (app* [:const "Tree.rec" [one]]
                           (lam "_" T nat) (lam "_" F nat)
                           (lam "children" F (lam "ih" nat (app* succ (b 0))))
                           [:nat 0]
                           (lam "head" T (lam "tail" F (lam "ih_h" nat (lam "ih_t" nat (add (b 1) (b 0))))))
                           t))]
    (is (= ["Tree" "Forest"] (k/mutual-group env "Tree")))
    (is (= 2 (:motives (k/decl env "Tree.rec"))))
    (is (= "motive_1" (second (k/infer env [:const "Tree.rec" [u]]))))
    (is (some? (k/infer env [:const "Forest.rec" [u]])))
    (is (k/defeq? env (size (node (fcons (node fnil) (fcons (node fnil) fnil)))) [:nat 3]))))

(deftest a-reflexive-type-is-positive
  ;; inductive W | sup : (Nat → W) → W
  (let [W [:const "W" []]
        env (added (pre/env) {:kind :inductive :levels [] :params 0
                              :types [{:name "W" :type type0
                                       :ctors [{:name "W.sup" :type (pi "f" (pi "a" nat W) W)}]}]})]
    (is (= 1 (count (:rules (k/decl env "W.rec")))))))

(deftest acc-eliminates-into-every-sort
  ;; inductive Acc {α : Sort u} (r : α → α → Prop) : α → Prop | intro (x : α) (h : (y : α) → r y x → Acc r y) : Acc r x
  ;; its one field that is no proof, x, is an index of the result: subsingleton elimination, so Acc.rec.{u_1, u}
  (let [A (fn [al r x] (app* [:const "Acc" [u]] al r x))
        rel (pi "a" (b 0) (pi "b" (b 1) prop))
        env (added (pre/env)
                   {:kind :inductive :levels ["u"] :params 2
                    :types [{:name "Acc" :type (pi "α" [:sort u] (pi "r" rel (pi "x" (b 1) prop)))
                             :ctors [{:name "Acc.intro"
                                      :type (pi "α" [:sort u]
                                                (pi "r" rel
                                                    (pi "x" (b 1)
                                                        (pi "h" (pi "y" (b 2)
                                                                    (pi "hr" (app* (b 2) (b 0) (b 1))
                                                                        (A (b 4) (b 3) (b 1))))
                                                            (A (b 3) (b 2) (b 1))))))}]}]})]
    (is (= ["u_1" "u"] (:levels (k/decl env "Acc.rec"))))
    (is (false? (:k (k/decl env "Acc.rec"))))))

;; ── conversion
(def list-nat (app* [:const "List" [zero]] nat))
(def lnil (app* [:const "List.nil" [zero]] nat))
(defn- lcons [h t] (app* [:const "List.cons" [zero]] nat h t))
(defn- length-nat [xs]
  (app* [:const "List.rec" [one zero]] nat (lam "_" list-nat nat) [:nat 0]
        (lam "h" nat (lam "t" list-nat (lam "ih" nat (app* succ (b 0)))))
        xs))

(deftest iota-over-a-list
  (let [env (pre/env)]
    (is (k/defeq? env (length-nat (lcons [:nat 7] (lcons [:nat 8] lnil))) [:nat 2]))
    (is (not (k/defeq? env (length-nat (lcons [:nat 7] lnil)) [:nat 2])))))

(deftest k-for-eq
  ;; h : 2 = 2 is a variable, not Eq.refl: Eq.rec still reduces (K); with h : 2 = 3 it does not
  (let [env (pre/env)
        motive (lam "b" nat (lam "t" (eq-nat [:nat 2] (b 0)) nat))
        cast (fn [to] (app* [:const "Eq.rec" [one one]] nat [:nat 2] motive [:nat 5] to (b 0)))]
    (is (k/defeq? env [["h" (eq-nat [:nat 2] [:nat 2])]] (cast [:nat 2]) [:nat 5]))
    (is (not (k/defeq? env [["h" (eq-nat [:nat 2] [:nat 3])]] (cast [:nat 3]) [:nat 5])))))

(deftest proofs-of-one-proposition-are-equal-and-values-are-not
  (let [env (pre/env)]
    (is (k/defeq? env [["p" prop] ["h1" (b 0)] ["h2" (b 1)]] (b 0) (b 1)) "proof irrelevance")
    (is (not (k/defeq? env [["a" nat] ["b" nat]] (b 0) (b 1))))))

(deftest eta-and-zeta
  (let [env (pre/env)]
    (is (k/defeq? env [["f" (pi "x" nat nat)]] (lam "x" nat (app* (b 1) (b 0))) (b 0)) "eta")
    (is (k/defeq? env [:let "x" nat [:nat 2] (add (b 0) (b 0))] [:nat 4]) "zeta")
    (is (k/defeq? env nat (k/infer env [:let "x" nat [:nat 2] (add (b 0) (b 0))])))))

(deftest nat-add-recurses-on-its-second-argument
  ;; n + 0 is n by computation; 0 + n is not (it needs induction): Lean's Nat.add, not another one
  (let [env (pre/env) ctx [["n" nat]]]
    (is (k/defeq? env ctx (add (b 0) [:nat 0]) (b 0)))
    (is (k/defeq? env ctx (add (b 0) [:nat 1]) (app* succ (b 0))))
    (is (not (k/defeq? env ctx (add [:nat 0] (b 0)) (b 0))))))

(deftest literals-and-constructors-are-one-nat
  (let [env (pre/env)
        f (fn [nm x y] (app* [:const nm []] x y))
        two64 [:nat 18446744073709551616N]]
    (is (k/defeq? env [:nat 0] [:const "Nat.zero" []]))
    (is (k/defeq? env [:nat 3] (app* succ (app* succ (app* succ [:const "Nat.zero" []])))))
    (is (k/defeq? env (f "Nat.sub" [:nat 2] [:nat 5]) [:nat 0]) "truncated subtraction")
    (is (k/defeq? env (f "Nat.div" [:nat 7] [:nat 0]) [:nat 0]) "n / 0 = 0")
    (is (k/defeq? env (f "Nat.mod" [:nat 7] [:nat 0]) [:nat 7]) "n % 0 = n")
    (is (k/defeq? env (f "Nat.beq" [:nat 3] [:nat 3]) [:const "Bool.true" []]))
    (is (k/defeq? env (f "Nat.ble" [:nat 4] [:nat 3]) [:const "Bool.false" []]))
    (is (k/defeq? env (f "Nat.mod" (add (f "Nat.mul" two64 two64) [:nat 5]) two64) [:nat 5]) "past 64 bits")))

(deftest the-literal-extension-agrees-with-its-definitions
  ;; each accelerated function against its own Nat.rec definition, the acceleration off, on every pair below 9
  (is (true? (k/nat-extension-agrees? (pre/env) 9))))

(deftest pi-types-live-in-imax
  (let [env (pre/env)]
    (is (k/defeq? env prop (k/infer env (pi "x" nat [:const "True" []]))) "(x : Nat) → True is a proposition")
    (is (k/defeq? env type0 (k/infer env (pi "x" prop nat))))))

(deftest universe-levels-are-leans-algebra
  (let [v [:param "v"]]
    (is (k/level-equiv? [:max u v] [:max v u]))
    (is (k/level-equiv? [:imax u zero] zero))
    (is (k/level-equiv? [:max u [:succ u]] [:succ u]))
    (is (k/level-equiv? [:imax u [:succ v]] [:max u [:succ v]]))
    (is (not (k/level-equiv? [:max one u] [:succ u])))
    (is (k/level-geq? [:succ u] u))
    (is (not (k/level-geq? u [:succ u])))
    (is (not (k/level-equiv? u v)))))

(deftest a-universe-polymorphic-definition
  (let [env (added (pre/env) {:kind :def :name "id" :levels ["u"]
                              :type (pi "α" [:sort u] (pi "a" (b 0) (b 1)))
                              :value (lam "α" [:sort u] (lam "a" (b 0) (b 0)))})]
    (is (k/defeq? env (app* [:const "id" [one]] nat [:nat 3]) [:nat 3]))
    (is (thrown? Exception (k/infer env (app* [:const "id" [zero]] nat [:nat 3]))) "Nat is no proposition")))

;; ── NEGATIVE: each refusal by its reason
(deftest refusals-name-their-reason
  (let [env (pre/env)
        nat2 (pi "n" nat (pi "m" nat nat))]
    (is (= :unknown-constant (refused env {:kind :def :name "x" :levels [] :type nat :value [:const "nope" []]})))
    (is (= :loose-bvar (refused env {:kind :def :name "x" :levels [] :type nat :value (b 0)})))
    (is (= :level-count (refused env {:kind :def :name "x" :levels [] :type type0 :value [:const "Nat" [zero]]})))
    (is (= :undeclared-level (refused env {:kind :axiom :name "x" :levels [] :type [:sort u]})))
    (is (= :duplicate-level (refused env {:kind :axiom :name "x" :levels ["u" "u"] :type [:sort u]})))
    (is (= :already-declared (refused env {:kind :def :name "Not" :levels [] :type nat :value [:nat 0]})))
    (is (= :not-a-type (refused env {:kind :axiom :name "x" :levels [] :type [:nat 0]})))
    (is (= :not-a-proposition (refused env {:kind :theorem :name "x" :levels [] :type nat :value [:nat 0]})))
    (is (= :type-mismatch (refused env {:kind :def :name "x" :levels [] :type nat :value [:const "Bool.true" []]})))
    (is (= :malformed-term (refused env {:kind :def :name "x" :levels [] :type nat :value [:fvar 0]})))
    (testing "the names the literal extension rests on admit the kernel's own declarations only"
      (is (= :reserved-name (refused (added (k/empty-env) (k/reserved-decl "Nat"))
                                     {:kind :def :name "Nat.add" :levels [] :type nat2
                                      :value (lam "n" nat (lam "m" nat (b 1)))})))
      (is (= :reserved-name (refused (k/empty-env)
                                     {:kind :inductive :levels [] :params 0
                                      :types [{:name "Nat" :type type0
                                               :ctors [{:name "Nat.zero" :type nat}]}]}))))
    (testing "an inductive's constructor must answer its own type, and stay in its universe"
      (is (= :bad-constructor (refused env {:kind :inductive :levels [] :params 0
                                            :types [{:name "C" :type type0 :ctors [{:name "C.mk" :type nat}]}]})))
      (is (= :universe (refused env {:kind :inductive :levels [] :params 0
                                     :types [{:name "Big" :type type0
                                              :ctors [{:name "Big.mk" :type (pi "α" type0 [:const "Big" []])}]}]}))))))
