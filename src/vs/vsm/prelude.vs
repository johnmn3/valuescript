(ns vs.vsm.prelude
  "vs.vsm.prelude — the base declarations VsM is written over (docs/type-system/U6-vsm-model.md §2.1), each under
   Lean 4's own name and with Lean's own shape, so the export `vs recheck` hands Lean is self-contained and Lean's
   kernel generates the same recursors this kernel does: Nat Bool (and the Nat functions the kernel's literal extension
   rests on, vs.vsm.kernel/reserved) List Option Prod Eq True False And Or Not Iff Exists Int PUnit.

   Every declaration is a kernel term checked by vs.vsm.kernel/add-decl; nothing here is trusted. The prelude declares
   NO axiom: propext and Classical.choice are added, with Lean's exact types, only if a proof ever needs them.

   `env` answers the checked environment (built once); `decls` is the list it is built from, in order."
  (:require [vs.vsm.kernel :as k]))

;; ── the prelude's own notation for a kernel term ─────────────────────────────────────────────────────────────────────
;; A string is the bound variable of that name when one is in scope, else the constant of that name with no universe
;; level; [:c name level…] a constant with levels; [:pi [name type bi?]… body] and [:lam …] binders; [:sort l] and
;; [:nat n] as they are; any other vector an application, head first.

(defn- index-of [scope nm]
  (loop [s scope i 0] (cond (empty? s) nil (= (first s) nm) i :else (recur (rest s) (inc i)))))

(declare tm)

(defn- bind [scope kind binders body]
  (if (empty? binders)
    (tm scope body)
    (let [[nm ty bi] (first binders)]
      [kind nm (tm scope ty) (bind (cons nm scope) kind (rest binders) body) (or bi :default)])))

(defn- tm [scope x]
  (cond (string? x) (let [i (index-of scope x)] (if (some? i) [:bvar i] [:const x []]))
        (keyword? (first x)) (case (first x)
                               :c [:const (second x) (vec (drop 2 x))]
                               (:sort :nat) x
                               (:pi :lam) (bind scope (first x) (butlast (rest x)) (last x)))
        :else (k/mk-app (tm scope (first x)) (map (fn [a] (tm scope a)) (rest x)))))

(defn- t [x] (tm () x))

(def ^:private u [:param "u"])
(def ^:private v [:param "v"])
(def ^:private u1 [:param "u_1"])
(def ^:private prop [:sort [:zero]])
(defn- type-of [l] [:sort [:succ l]])

(defn- ind
  "one inductive type: its universe parameters, parameter count, name, type and constructors [[name type]…]"
  [levels params nm ty cs]
  {:kind :inductive :levels levels :params params
   :types [{:name nm :type (t ty) :ctors (mapv (fn [[cn ct]] {:name cn :type (t ct)}) cs)}]})

(def decls
  "the prelude, in dependency order"
  [(k/reserved-decl "Nat")
   (k/reserved-decl "Bool")
   (k/reserved-decl "Nat.pred")
   (k/reserved-decl "Nat.add")
   (k/reserved-decl "Nat.sub")
   (k/reserved-decl "Nat.mul")
   (k/reserved-decl "Nat.beq")
   (k/reserved-decl "Nat.ble")
   (k/reserved-decl "Nat.div")
   (k/reserved-decl "Nat.mod")

   ;; inductive List (α : Type u) : Type u | nil | cons (head : α) (tail : List α)
   (ind ["u"] 1 "List" [:pi ["α" (type-of u)] (type-of u)]
        [["List.nil" [:pi ["α" (type-of u) :implicit] [[:c "List" u] "α"]]]
         ["List.cons" [:pi ["α" (type-of u) :implicit] ["head" "α"] ["tail" [[:c "List" u] "α"]] [[:c "List" u] "α"]]]])

   ;; inductive Option (α : Type u) : Type u | none | some (val : α)
   (ind ["u"] 1 "Option" [:pi ["α" (type-of u)] (type-of u)]
        [["Option.none" [:pi ["α" (type-of u) :implicit] [[:c "Option" u] "α"]]]
         ["Option.some" [:pi ["α" (type-of u) :implicit] ["val" "α"] [[:c "Option" u] "α"]]]])

   ;; structure Prod (α : Type u) (β : Type v) : Type (max u v) | mk (fst : α) (snd : β)
   (ind ["u" "v"] 2 "Prod" [:pi ["α" (type-of u)] ["β" (type-of v)] (type-of [:max u v])]
        [["Prod.mk" [:pi ["α" (type-of u) :implicit] ["β" (type-of v) :implicit] ["fst" "α"] ["snd" "β"]
                     [[:c "Prod" u v] "α" "β"]]]])

   ;; inductive Eq {α : Sort u_1} (a : α) : α → Prop | refl : Eq a a
   (ind ["u_1"] 2 "Eq" [:pi ["α" [:sort u1] :implicit] ["a" "α"] ["b" "α"] prop]
        [["Eq.refl" [:pi ["α" [:sort u1] :implicit] ["a" "α"] [[:c "Eq" u1] "α" "a" "a"]]]])

   (ind [] 0 "True" prop [["True.intro" "True"]])
   (ind [] 0 "False" prop [])

   ;; structure And (a b : Prop) : Prop | intro (left : a) (right : b)
   (ind [] 2 "And" [:pi ["a" prop] ["b" prop] prop]
        [["And.intro" [:pi ["a" prop :implicit] ["b" prop :implicit] ["left" "a"] ["right" "b"] ["And" "a" "b"]]]])

   ;; inductive Or (a b : Prop) : Prop | inl (h : a) | inr (h : b)
   (ind [] 2 "Or" [:pi ["a" prop] ["b" prop] prop]
        [["Or.inl" [:pi ["a" prop :implicit] ["b" prop :implicit] ["h" "a"] ["Or" "a" "b"]]]
         ["Or.inr" [:pi ["a" prop :implicit] ["b" prop :implicit] ["h" "b"] ["Or" "a" "b"]]]])

   ;; def Not (a : Prop) : Prop := a → False
   {:kind :def :name "Not" :levels [] :type (t [:pi ["a" prop] prop])
    :value (t [:lam ["a" prop] [:pi ["h" "a"] "False"]])}

   ;; structure Iff (a b : Prop) : Prop | intro (mp : a → b) (mpr : b → a)
   (ind [] 2 "Iff" [:pi ["a" prop] ["b" prop] prop]
        [["Iff.intro" [:pi ["a" prop :implicit] ["b" prop :implicit]
                       ["mp" [:pi ["h" "a"] "b"]] ["mpr" [:pi ["h" "b"] "a"]] ["Iff" "a" "b"]]]])

   ;; inductive Exists {α : Sort u} (p : α → Prop) : Prop | intro (w : α) (h : p w)
   (ind ["u"] 2 "Exists" [:pi ["α" [:sort u] :implicit] ["p" [:pi ["x" "α"] prop]] prop]
        [["Exists.intro" [:pi ["α" [:sort u] :implicit] ["p" [:pi ["x" "α"] prop] :implicit] ["w" "α"] ["h" ["p" "w"]]
                          [[:c "Exists" u] "α" "p"]]]])

   ;; inductive Int : Type | ofNat : Nat → Int | negSucc : Nat → Int
   (ind [] 0 "Int" (type-of [:zero])
        [["Int.ofNat" [:pi ["a" "Nat"] "Int"]]
         ["Int.negSucc" [:pi ["a" "Nat"] "Int"]]])

   ;; inductive PUnit : Sort u | unit — the motive vs.vsm.surface gives the types of a mutual block a match or a
   ;; defrec does not take apart
   (ind ["u"] 0 "PUnit" [:sort u] [["PUnit.unit" [:c "PUnit" u]]])])

(defn build
  "the environment of `decls` over `env0`; throws, naming the declaration, if the kernel refuses one"
  [env0 ds]
  (reduce (fn [env d]
            (let [r (k/add-decl env d)]
              (if (some? (:error r))
                (throw (ex-info (str "vs.vsm.prelude: the kernel refused " (get-in r [:error :decl]) ": "
                                     (get-in r [:error :detail]))
                                (:error r)))
                (:env r))))
          env0 ds))

(def ^:private cache (atom nil))

(defn env
  "the checked prelude environment"
  []
  (or @cache (reset! cache (build (k/empty-env) decls))))
