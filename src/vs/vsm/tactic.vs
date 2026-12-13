(ns vs.vsm.tactic
  "vs.vsm.tactic — tactics that build proof terms for vs.vsm.kernel (docs/type-system/U6-vsm-model.md §2.1, §2.2).

   OUTSIDE THE TRUST BASE. A tactic only builds a term; `prove` hands the finished term to vs.vsm.kernel/add-decl as a
   theorem, and the kernel checks every step of it. A wrong tactic is a refusal there, never a wrong theorem.

   A goal is a hole with a context and a target: {:id :ctx [[name type] …] :target T :tag}. Its solution is a CLOSED
   term, λ ctx. body, and wherever the hole stands in another term it stands applied to its context's variables, so
   a term that holds holes can be lifted and placed under binders like any other.

   (prove env name statement tactics)       statement: a kernel term, a closed proposition
   (prove env name statement tactics opts)  opts: {:levels [names] :open [prefixes]}
     → {:env env'} with the theorem `name` added, or {:error {:reason :detail …}}: the kernel's refusal, or the
       tactic that failed with the goal it failed on.

   The tactics (a script is a vector of these forms; each works on the first goal):
     (intro x y …) (intros)            (exact e)            (apply e)           (rfl)
     (constructor) (left) (right) (exists w …) (exfalso) (assumption) (contradiction) (trivial)
     (have h T tac …)                   the tactics prove T; without them T is the next goal
     (show T) (change T)                T is definitionally the target
     (unfold f g …) (unfold f :at h)    (whnf) (norm)        reduce the target; (whnf :at h) a hypothesis. A match
                                        that waits on a term that does not reduce is left showing that term
     (rw e) (rw (<- e)) (rw e :at h)    e : a = b, written in full
     (symm) (subst h)
     (cases x) (cases x (ctor [names] tac …) …)             take a variable apart
     (induction x) (induction x (ctor [names] tac …) …)     the same, with the hypotheses of induction
     (generalize e x) (generalize e x :eq h)                e becomes the variable x everywhere in the target
     (discriminate h)                   h : C a… = D b…, two constructors: closes the goal
     (injection h h1 h2 …)              h : C a… = C b…: one hypothesis a field, a_i = b_i
     (whnf :opaque [f …]) (norm :opaque [f …])              reduce, the definitions named kept folded
     (simp f g …) (simp f g … :at h)    normal form with ONLY the definitions named unfolded
     (revert x …) (clear x …) (specialize h a …)
     (try t) (first t1 t2 …) (repeat t) (all t …) (next t …) (seq t …) (skip)
     (admit)                            closes the goal with the axiom sorryAx, which axioms-of then reports"
  (:require [clojure.string :as str]
            [vs.vsm.kernel :as k]
            [vs.vsm.surface :as surf]))

;; ── refusals ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(declare show-goal)

(defn- fail!
  ([msg] (throw (ex-info (str "vs.vsm.tactic: " msg) {:vsm/tactic true})))
  ([goal msg] (throw (ex-info (str "vs.vsm.tactic: " msg "\n" (show-goal goal)) {:vsm/tactic true}))))

;; ── printing a term with the names of its context ────────────────────────────────────────────────────────────────────

(defn- pp* [names t d]
  (if (zero? d)
    "…"
    (case (nth t 0)
      :bvar (let [i (nth t 1) n (count names)] (if (< i n) (nth names (- (- n 1) i)) (str "#" i)))
      :sort (let [l (nth t 1)] (cond (= l [:zero]) "Prop" (= l [:succ [:zero]]) "Type" :else (str "(Sort " (pr-str l) ")")))
      :const (nth t 1)
      :nat (str (nth t 1))
      :app (str "(" (pp* names (k/app-fn t) (dec d)) " "
                (str/join " " (map (fn [a] (pp* names a (dec d))) (k/app-args t))) ")")
      :lam (str "(fun [" (nth t 1) " " (pp* names (nth t 2) (dec d)) "] " (pp* (conj names (nth t 1)) (nth t 3) (dec d)) ")")
      :pi (if (k/has-loose-bvar? (nth t 3) 0)
            (str "(forall [" (nth t 1) " " (pp* names (nth t 2) (dec d)) "] " (pp* (conj names (nth t 1)) (nth t 3) (dec d)) ")")
            (str "(=> " (pp* names (nth t 2) (dec d)) " " (pp* (conj names (nth t 1)) (nth t 3) (dec d)) ")"))
      :let (str "(let [" (nth t 1) " " (pp* names (nth t 3) (dec d)) "] " (pp* (conj names (nth t 1)) (nth t 4) (dec d)) ")")
      (pr-str t))))

(defn pp
  "a term of the context ctx as text, its variables by name"
  ([ctx t] (pp ctx t 12))
  ([ctx t d] (pp* (mapv (fn [e] (nth e 0)) ctx) t d)))

(defn show-goal
  "a goal as text: its hypotheses, a line each, then its target"
  [g]
  (let [ctx (:ctx g)]
    (str (apply str (map-indexed (fn [i [nm ty]] (str "  " nm " : " (pp (subvec ctx 0 i) ty) "\n")) ctx))
         "  ⊢ " (pp ctx (:target g)))))

;; ── terms over a context ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- vars
  "the variables of a context of n entries, outermost first"
  [n]
  (mapv (fn [i] [:bvar (- (- n 1) i)]) (range n)))

(defn- lam-ctx [ctx body] (reduce (fn [acc [nm ty]] [:lam nm ty acc :default]) body (rseq (vec ctx))))
(defn- pi-ctx [ctx body] (reduce (fn [acc [nm ty]] [:pi nm ty acc :default]) body (rseq (vec ctx))))

(defn- hole? [t] (and (= :const (nth t 0)) (str/starts-with? (nth t 1) "?g.")))

(defn- beta-app
  "f applied to args, the lambdas of f opened as far as there are arguments"
  [f args]
  (loop [f f args (seq args)]
    (cond (nil? args) f
          (= :lam (nth f 0)) (recur (k/instantiate (nth f 3) (first args)) (next args))
          :else (k/mk-app f args))))

(defn- beta-head
  "t with its head redexes reduced"
  [t]
  (if (= :app (nth t 0))
    (let [f (k/app-fn t)]
      (if (= :lam (nth f 0))
        (beta-head (beta-app f (k/app-args t)))
        t))
    t))

(defn- beta-tele
  "a telescope Π x…, B with the head redexes of each domain and of B reduced (a recursor's minor premise, once its
   motive is a lambda)"
  [t]
  (let [t (beta-head t)]
    (if (= :pi (nth t 0))
      [:pi (nth t 1) (beta-tele (nth t 2)) (beta-tele (nth t 3)) (k/bi-of t)]
      t)))

(defn- loose-below?
  "does t name any of the variables 0 … n-1"
  [t n]
  (boolean (some (fn [i] (k/has-loose-bvar? t i)) (range n))))

(defn- rename
  "t with each free variable v (counted from depth d) replaced by the variable (f v)"
  [t f d]
  (case (nth t 0)
    :bvar (let [i (nth t 1)] (if (< i d) t [:bvar (+ d (f (- i d)))]))
    :app [:app (rename (nth t 1) f d) (rename (nth t 2) f d)]
    (:lam :pi) [(nth t 0) (nth t 1) (rename (nth t 2) f d) (rename (nth t 3) f (inc d)) (k/bi-of t)]
    :let [:let (nth t 1) (rename (nth t 2) f d) (rename (nth t 3) f d) (rename (nth t 4) f (inc d))]
    t))

(defn- abstract
  "[body found?]: t with each subterm equal to x replaced by the variable d (x raised as it goes under binders, and
   every other free variable raised by one): the body of λ v. t[x := v]"
  [t x d]
  (let [found (atom false)
        go (fn go [t d]
             (if (k/aeq? t (k/lift x d))
               (do (reset! found true) [:bvar d])
               (case (nth t 0)
                 :bvar (if (< (nth t 1) d) t [:bvar (inc (nth t 1))])
                 :app [:app (go (nth t 1) d) (go (nth t 2) d)]
                 (:lam :pi) [(nth t 0) (nth t 1) (go (nth t 2) d) (go (nth t 3) (inc d)) (k/bi-of t)]
                 :let [:let (nth t 1) (go (nth t 2) d) (go (nth t 3) d) (go (nth t 4) (inc d))]
                 t)))
        r (go t d)]
    [r @found]))

;; ── the proof state ──────────────────────────────────────────────────────────────────────────────────────────────────
;; ps: {:env :n :sol {id closed-term} :goals [goal …] :opts}

(defn- new-goal
  "[ps' goal]: a fresh goal"
  [ps ctx target tag]
  (let [n (inc (:n ps))]
    [(assoc ps :n n) {:id (str "?g." n) :ctx (vec ctx) :target target :tag tag}]))

(defn- occ
  "the goal g where it stands in a term under exactly its own context"
  [g]
  (k/mk-app [:const (:id g) []] (vars (count (:ctx g)))))

(defn- assign
  "ps with goal g solved by body, a term of g's context"
  [ps g body]
  (assoc-in ps [:sol (:id g)] (lam-ctx (:ctx g) body)))

(defn- resolve-term
  "t with every solved hole replaced by its solution; an unsolved hole is a refusal"
  [sol memo t]
  (let [sol-of (fn [id]
                 (or (get @memo id)
                     (let [s (get sol id)]
                       (when (nil? s) (fail! (str "the proof leaves the goal " id " open")))
                       (let [r (resolve-term sol memo s)]
                         (swap! memo assoc id r)
                         r))))]
    (case (nth t 0)
      :const (if (hole? t) (sol-of (nth t 1)) t)
      :app (let [f (k/app-fn t)]
             (if (hole? f)
               (beta-app (sol-of (nth f 1)) (map (fn [a] (resolve-term sol memo a)) (k/app-args t)))
               [:app (resolve-term sol memo (nth t 1)) (resolve-term sol memo (nth t 2))]))
      (:lam :pi) [(nth t 0) (nth t 1) (resolve-term sol memo (nth t 2)) (resolve-term sol memo (nth t 3)) (k/bi-of t)]
      :let [:let (nth t 1) (resolve-term sol memo (nth t 2)) (resolve-term sol memo (nth t 3))
            (resolve-term sol memo (nth t 4))]
      t)))

(defn- eopts [ps g extra] (merge {:ctx (:ctx g) :open (:open (:opts ps)) :levels (:levels (:opts ps))} extra))

(defn- elab
  "[term type] of a surface form in goal g's context"
  ([ps g x] (surf/elab-term (:env ps) x (eopts ps g {})))
  ([ps g x expected] (surf/elab-term (:env ps) x (eopts ps g {:expected expected}))))

(defn- whnf [ps g t] (k/whnf (:env ps) (:ctx g) t))

(defn- hyp
  "the hypothesis named nm of goal g: [position term type], the type in g's context"
  [g nm]
  (let [ctx (:ctx g) n (count ctx) nm (str nm)]
    (loop [p (dec n)]
      (cond (neg? p) (fail! g (str "no hypothesis " nm))
            (= nm (nth (nth ctx p) 0)) [p [:bvar (- (- n 1) p)] (k/lift (nth (nth ctx p) 1) (- n p))]
            :else (recur (dec p))))))

(defn- sort-level
  "the universe level of the sort the type T (of g's context) lives in"
  [ps g T]
  (let [s (whnf ps g (k/infer (:env ps) (:ctx g) T))]
    (when-not (= :sort (nth s 0)) (fail! g (str "not a type: " (pp (:ctx g) T))))
    (nth s 1)))

(defn- eq-parts
  "{:level :type :lhs :rhs} of T when it is an equation (after reduction to weak head normal form), else nil"
  [ps g T]
  (let [w (let [f (k/app-fn T)] (if (and (= :const (nth f 0)) (= "Eq" (nth f 1))) T (whnf ps g T)))
        f (k/app-fn w)
        args (k/app-args w)]
    (when (and (= :const (nth f 0)) (= "Eq" (nth f 1)) (= 3 (count args)))
      {:level (nth (nth f 2) 0) :type (nth args 0) :lhs (nth args 1) :rhs (nth args 2)})))

(defn- eq-term [l A a b] (k/mk-app [:const "Eq" [l]] [A a b]))

(defn- eq-symm
  "a proof of b = a from e : a = b"
  [l A a b e]
  (k/mk-app [:const "Eq.rec" [[:zero] l]]
            [A a
             [:lam "x" A [:lam "h" (eq-term l (k/lift A 1) (k/lift a 1) [:bvar 0])
                          (eq-term l (k/lift A 2) [:bvar 1] (k/lift a 2)) :default] :default]
             (k/mk-app [:const "Eq.refl" [l]] [A a])
             b e]))

;; ── the tactics ──────────────────────────────────────────────────────────────────────────────────────────────────────
;; a tactic: (fn [ps g args]) → ps', the goal g already taken off (:goals ps); what it opens it puts in front

(defn- push-goals [ps gs] (update ps :goals (fn [old] (into (vec gs) old))))

(defn- intro1 [ps g nm]
  (let [t (:target g)
        w (if (= :pi (nth t 0)) t (whnf ps g t))]
    (when-not (= :pi (nth w 0)) (fail! g "intro: the target is not a function type"))
    (let [nm (if (or (nil? nm) (= "_" (str nm))) (nth w 1) (str nm))
          [ps g2] (new-goal ps (conj (:ctx g) [nm (nth w 2)]) (nth w 3) (:tag g))]
      [(assign ps g [:lam nm (nth w 2) (occ g2) (k/bi-of w)]) g2])))

(defn- t-intro [ps g args]
  (loop [ps ps g g names (seq (if (empty? args) [nil] args))]
    (if (nil? names)
      (push-goals ps [g])
      (let [[ps g2] (intro1 ps g (first names))]
        (recur ps g2 (next names))))))

(defn- t-intros [ps g _]
  (loop [ps ps g g]
    (if (= :pi (nth (:target g) 0))
      (let [[ps g2] (intro1 ps g nil)] (recur ps g2))
      (push-goals ps [g]))))

(defn- t-exact [ps g [x]]
  (let [[t _] (elab ps g x (:target g))]
    (assign ps g t)))

(defn- t-apply [ps g [x]]
  (let [r (surf/elab-apply (:env ps) x (:target g) (eopts ps g {}))
        ;; each open argument becomes a goal of this context
        [ps gs m] (reduce (fn [[ps gs m] [hn ty]]
                            (when (some (fn [[other _]] (surf/names-const? ty other)) (:holes r))
                              (fail! g (str "apply: an argument's type depends on another that the target does not fix; "
                                            "give it: (apply (f a …))")))
                            (let [[ps g2] (new-goal ps (:ctx g) ty (:tag g))]
                              [ps (conj gs g2) (assoc m hn (occ g2))]))
                          [ps [] {}] (:holes r))]
    (push-goals (assign ps g (surf/replace-consts (:term r) m)) gs)))

(defn- t-rfl [ps g _]
  (let [e (eq-parts ps g (:target g))]
    (when (nil? e) (fail! g "rfl: the target is not an equation"))
    (assign ps g (k/mk-app [:const "Eq.refl" [(:level e)]] [(:type e) (:lhs e)]))))

(defn- ind-app
  "{:name :levels :args :decl} of T when it is an inductive type applied (after weak head normalization), else nil"
  [ps g T]
  (let [w (whnf ps g T)
        f (k/app-fn w)
        d (when (= :const (nth f 0)) (k/decl (:env ps) (nth f 1)))]
    (when (= :induct (:kind d))
      {:name (nth f 1) :levels (nth f 2) :args (k/app-args w) :decl d})))

(defn- t-ctor
  "apply the i-th constructor of the target's type (i nil: its only one)"
  [ps g i]
  (let [ia (ind-app ps g (:target g))
        _ (when (nil? ia) (fail! g "the target is not an inductive type"))
        cs (:ctors (:decl ia))
        c (cond (some? i) (nth cs i nil)
                (= 1 (count cs)) (first cs)
                :else nil)]
    (when (nil? c) (fail! g (str "constructor: " (:name ia) " has " (count cs) " constructors; apply one by name")))
    (t-apply ps g [(symbol c)])))

(defn- t-exists [ps g ws]
  (loop [ps ps g g ws (seq ws)]
    (if (nil? ws)
      (push-goals ps [g])
      (let [w (whnf ps g (:target g))
            f (k/app-fn w)
            args (k/app-args w)]
        (when-not (and (= :const (nth f 0)) (= "Exists" (nth f 1)) (= 2 (count args)))
          (fail! g "exists: the target is not an existential"))
        (let [[A p] args
              [wt _] (elab ps g (first ws) A)
              [ps g2] (new-goal ps (:ctx g) (beta-head [:app p wt]) (:tag g))]
          (recur (assign ps g (k/mk-app [:const "Exists.intro" (nth f 2)] [A p wt (occ g2)])) g2 (next ws)))))))

(defn- t-exfalso [ps g _]
  (let [l (sort-level ps g (:target g))
        [ps g2] (new-goal ps (:ctx g) [:const "False" []] (:tag g))]
    (push-goals (assign ps g (k/mk-app [:const "False.rec" [l]]
                                       [[:lam "_" [:const "False" []] (k/lift (:target g) 1) :default] (occ g2)]))
                [g2])))

(defn- t-assumption [ps g _]
  (let [ctx (:ctx g) n (count ctx)
        hit (some (fn [p]
                    (let [ty (k/lift (nth (nth ctx p) 1) (- n p))]
                      (when (or (k/aeq? ty (:target g))
                                (try (k/defeq? (:env ps) ctx ty (:target g)) (catch :default _ false)))
                        [:bvar (- (- n 1) p)])))
                  (reverse (range n)))]
    (when (nil? hit) (fail! g "assumption: no hypothesis is the target"))
    (assign ps g hit)))

(defn- t-contradiction [ps g _]
  (let [ctx (:ctx g) n (count ctx)
        tys (mapv (fn [p] (k/lift (nth (nth ctx p) 1) (- n p))) (range n))
        var (fn [p] [:bvar (- (- n 1) p)])
        l (sort-level ps g (:target g))
        from-false (fn [f] (k/mk-app [:const "False.rec" [l]]
                                     [[:lam "_" [:const "False" []] (k/lift (:target g) 1) :default] f]))
        false? (fn [t] (and (= :const (nth t 0)) (= "False" (nth t 1))))
        hit (or (some (fn [p] (when (false? (whnf ps g (nth tys p))) (from-false (var p)))) (range n))
                ;; h : a → False beside h' : a
                (some (fn [p]
                        (let [w (whnf ps g (nth tys p))]
                          (when (and (= :pi (nth w 0)) (not (k/has-loose-bvar? (nth w 3) 0))
                                     (false? (whnf ps g (k/lift (nth w 3) -1))))
                            (some (fn [q] (when (k/aeq? (nth tys q) (nth w 2)) (from-false [:app (var p) (var q)])))
                                  (range n)))))
                      (range n)))]
    (when (nil? hit) (fail! g "contradiction: no hypothesis is False, and none is the negation of another"))
    (assign ps g hit)))

(declare run-tactics)

(defn- t-have [ps g [nm tf & tacs]]
  (let [T (surf/elab-type (:env ps) tf (eopts ps g {}))
        [ps g1] (new-goal ps (:ctx g) T (:tag g))
        [ps g2] (new-goal ps (conj (:ctx g) [(str nm) T]) (k/lift (:target g) 1) (:tag g))
        ps (assign ps g [:app [:lam (str nm) T (occ g2) :default] (occ g1)])]
    (if (empty? tacs)
      (push-goals ps [g1 g2])
      ;; the tactics close the lemma, alone
      (let [rest-goals (:goals ps)
            ps (run-tactics (assoc ps :goals [g1]) tacs)]
        (when (seq (:goals ps)) (fail! (first (:goals ps)) (str "have " nm ": its tactics leave a goal open")))
        (assoc ps :goals (into [g2] rest-goals))))))

(defn- retarget
  "g's target replaced by T, which the kernel will find definitionally equal"
  [ps g T]
  (let [[ps g2] (new-goal ps (:ctx g) T (:tag g))]
    (push-goals (assign ps g (occ g2)) [g2])))

(defn- t-show [ps g [tf]]
  (let [T (surf/elab-type (:env ps) tf (eopts ps g {}))]
    (when-not (k/defeq? (:env ps) (:ctx g) T (:target g)) (fail! g (str "show: not the target: " (pp (:ctx g) T))))
    (retarget ps g T)))

(defn- unfold-in
  "t with each constant of `names` that is a definition replaced by its value, head redexes reduced"
  [env names t]
  (let [go (fn go [t]
             (case (nth t 0)
               :const (let [d (when (contains? names (nth t 1)) (k/decl env (nth t 1)))]
                        (if (and (some? d) (= :def (:kind d)))
                          (k/inst-levels (:value d) (zipmap (:levels d) (nth t 2)))
                          t))
               :app (let [f (go (k/app-fn t))
                          args (map go (k/app-args t))]
                      (if (= :lam (nth f 0)) (beta-head (beta-app f args)) (k/mk-app f args)))
               (:lam :pi) [(nth t 0) (nth t 1) (go (nth t 2)) (go (nth t 3)) (k/bi-of t)]
               :let [:let (nth t 1) (go (nth t 2)) (go (nth t 3)) (go (nth t 4))]
               t))]
    (go t)))

(defn- norm
  "t fully reduced: weak head normal form at every level"
  [env ctx t]
  (k/norm env ctx t))

(defn- replace-hyp
  "g with the type of its hypothesis at position p replaced by T (definitionally the same type)"
  [ps g p T]
  (let [ctx (:ctx g)
        [ps g2] (new-goal ps (assoc ctx p [(nth (nth ctx p) 0) T]) (:target g) (:tag g))]
    (push-goals (assign ps g (occ g2)) [g2])))

(defn- at-hyp
  "[names-or-args hyp-name]: the words of a tactic before a trailing :at h"
  [args]
  (let [n (count args)]
    (if (and (>= n 2) (= :at (nth args (- n 2))))
      [(vec (take (- n 2) args)) (nth args (- n 1))]
      [(vec args) nil])))

(defn- const-names
  "the constants a tactic's words name, each resolved under the open prefixes; a word that names none is a refusal"
  [ps names]
  (mapv (fn [s]
          (or (surf/resolve-name (:env ps) (str s) (:open (:opts ps)))
              (fail! (str "no constant " s))))
        names))

(defn- kw-opts
  "[words {option value}] of a tactic's words: `:at h`, `:opaque [f …]`, `:eq h`, `:motives {…}` are options"
  [args]
  (loop [xs (seq args) pos [] m {}]
    (cond (nil? xs) [pos m]
          (and (keyword? (first xs)) (some? (next xs))) (recur (nnext xs) pos (assoc m (first xs) (second xs)))
          :else (recur (next xs) (conj pos (first xs)) m))))

(defn- opaque-env
  "env with each definition named read as a constant that has no value, so that reduction leaves it folded. It is
   used only to COMPUTE a reduct: the kernel checks the step it stands for in the real environment"
  [ps names]
  (let [env (:env ps)
        names (const-names ps names)]
    (if (empty? names)
      env
      (update env :decls
              (fn [ds] (reduce (fn [ds nm]
                                 (let [d (get ds nm)]
                                   (if (and (some? d) (= :def (:kind d)))
                                     (assoc ds nm (assoc (dissoc d :value) :kind :axiom))
                                     ds)))
                               ds names))))))

(defn- only-env
  "env with every definition but those named read as a constant that has no value: reduction over it unfolds the
   named definitions and nothing else (beta and the recursors' rules always apply)"
  [ps names]
  (let [env (:env ps)
        keep (set (const-names ps names))]
    (update env :decls
            (fn [ds] (reduce (fn [ds nm]
                               (let [d (get ds nm)]
                                 (if (and (= :def (:kind d)) (not (contains? keep nm)))
                                   (assoc ds nm (assoc (dissoc d :value) :kind :axiom))
                                   ds)))
                             ds (:order env))))))

(defn- t-unfold [ps g args]
  (let [[names h] (at-hyp args)
        names (set (map (fn [s] (surf/resolve-name (:env ps) (str s) (:open (:opts ps)))) names))]
    (if (some? h)
      (let [[p _ _] (hyp g h)
            ty (nth (nth (:ctx g) p) 1)]
        (replace-hyp ps g p (unfold-in (:env ps) names ty)))
      (retarget ps g (unfold-in (:env ps) names (:target g))))))

(defn- hnf
  "weak head normal form; and where that is a recursor waiting on its major premise, the major premise in the same
   form, so that a match on a term that does not reduce shows the term it waits for"
  [env ctx t]
  (let [w (k/whnf env ctx t)
        f (k/app-fn w)
        d (when (= :const (nth f 0)) (k/decl env (nth f 1)))]
    (if (= :rec (:kind d))
      (let [args (vec (k/app-args w))
            mi (+ (:params d) (:motives d) (:minors d) (:indices d))]
        (if (< mi (count args))
          (k/mk-app f (assoc args mi (hnf env ctx (nth args mi))))
          w))
      w)))

(defn- t-whnf [ps g args]
  (let [[_ o] (kw-opts args)
        env (opaque-env ps (:opaque o))
        h (:at o)]
    (if (some? h)
      (let [[p _ _] (hyp g h)
            pre (subvec (:ctx g) 0 p)]
        (replace-hyp ps g p (hnf env pre (nth (nth (:ctx g) p) 1))))
      (retarget ps g (hnf env (:ctx g) (:target g))))))

(defn- t-norm [ps g args]
  (let [[_ o] (kw-opts args)
        env (opaque-env ps (:opaque o))
        h (:at o)]
    (if (some? h)
      (let [[p _ _] (hyp g h)
            pre (subvec (:ctx g) 0 p)]
        (replace-hyp ps g p (norm env pre (nth (nth (:ctx g) p) 1))))
      (retarget ps g (norm env (:ctx g) (:target g))))))

(defn- t-simp
  "(simp f g …) (simp f g … :at h): the target, or h, in normal form with only the definitions named unfolded"
  [ps g args]
  (let [[names o] (kw-opts args)
        env (only-env ps names)
        h (:at o)]
    (if (some? h)
      (let [[p _ _] (hyp g h)
            pre (subvec (:ctx g) 0 p)]
        (replace-hyp ps g p (norm env pre (nth (nth (:ctx g) p) 1))))
      (retarget ps g (norm env (:ctx g) (:target g))))))

(defn- rewrite-term
  "[P new proof-of]: T rewritten by e : a = b (rev?: b replaced by a). P is the body of λ x. T[from := x]; new is
   T[from := to]; (proof-of q) proves T from q : new"
  [ps g T x]
  (let [rev? (and (seq? x) (= '<- (first x)))
        [et eT] (elab ps g (if rev? (second x) x))
        e (eq-parts ps g eT)
        _ (when (nil? e) (fail! g (str "rw: not an equation: " (pp (:ctx g) eT))))
        l (:level e) A (:type e)
        [from to] (if rev? [(:rhs e) (:lhs e)] [(:lhs e) (:rhs e)])
        [P found?] (abstract T from 0)
        _ (when-not found? (fail! g (str "rw: no occurrence of " (pp (:ctx g) from))))
        new (k/instantiate P to)
        pl (sort-level ps g T)
        ;; Eq.rec.{pl,l} A to (λ x _, P x) q from (h : to = from)
        h (if rev? et (eq-symm l A (:lhs e) (:rhs e) et))
        motive [:lam "x" A [:lam "h" (eq-term l (k/lift A 1) (k/lift to 1) [:bvar 0]) (k/lift P 1) :default] :default]]
    {:new new
     :proof (fn [q] (k/mk-app [:const "Eq.rec" [pl l]] [A to motive q from h]))
     ;; the other way, for a hypothesis: from hq : T, a proof of new
     :forward (fn [hq]
                (let [h2 (if rev? (eq-symm l A (:lhs e) (:rhs e) et) et)
                      motive2 [:lam "x" A [:lam "h" (eq-term l (k/lift A 1) (k/lift from 1) [:bvar 0]) (k/lift P 1) :default]
                               :default]]
                  (k/mk-app [:const "Eq.rec" [pl l]] [A from motive2 hq to h2])))}))

(defn- t-rw [ps g args]
  (let [[xs h] (at-hyp args)]
    (reduce
     (fn [ps x]
       (let [g (first (:goals ps))
             ps (update ps :goals (fn [gs] (vec (rest gs))))]
         (if (some? h)
           ;; a new hypothesis of the rewritten type, under the same name
           (let [[_ hv hT] (hyp g h)
                 r (rewrite-term ps g hT x)
                 [ps g2] (new-goal ps (conj (:ctx g) [(str h) (:new r)]) (k/lift (:target g) 1) (:tag g))]
             (push-goals (assign ps g [:app [:lam (str h) (:new r) (occ g2) :default] ((:forward r) hv)]) [g2]))
           (let [r (rewrite-term ps g (:target g) x)
                 [ps g2] (new-goal ps (:ctx g) (:new r) (:tag g))
                 ps (push-goals (assign ps g ((:proof r) (occ g2))) [g2])
                 e (eq-parts ps g2 (:target g2))]
             ;; as Lean's rw does: an equation whose sides are now the same term is closed
             (if (and (some? e) (k/aeq? (:lhs e) (:rhs e)))
               (t-rfl (update ps :goals (fn [gs] (vec (rest gs)))) g2 nil)
               ps)))))
     (push-goals ps [g]) xs)))

(defn- t-symm [ps g _]
  (let [e (eq-parts ps g (:target g))]
    (when (nil? e) (fail! g "symm: the target is not an equation"))
    (let [[ps g2] (new-goal ps (:ctx g) (eq-term (:level e) (:type e) (:rhs e) (:lhs e)) (:tag g))]
      (push-goals (assign ps g (eq-symm (:level e) (:type e) (:rhs e) (:lhs e) (occ g2))) [g2]))))

;; ── taking a variable apart: cases and induction ─────────────────────────────────────────────────────────────────────

(defn- elim
  "the recursor of x's type over goal g. x : I ps is, with each index a variable of the context that the parameters do
   not name. The context from the first of those variables on is put in the order (indices, x, the rest) and the
   motive is λ indices x. Π rest. target, so every hypothesis that depends on x is generalized with it. Answers
   [ps' goals]: a goal for each constructor, its fields (and with ih? their hypotheses of induction) named by
   `names-of` (a function of the constructor's name → a vector of names, or nil), the rest introduced again."
  [ps g xname ih? names-of]
  (let [env (:env ps)
        ctx (:ctx g)
        n (count ctx)
        [p _ xT] (hyp g xname)
        ia (ind-app ps g xT)
        _ (when (nil? ia) (fail! g (str xname " is not of an inductive type")))
        d (:decl ia)
        np (:params d)
        ni (:indices d)
        params (subvec (:args ia) 0 np)
        idx (subvec (:args ia) np)
        pos-of (fn [t] (- (- n 1) (nth t 1)))
        _ (doseq [i idx]
            (when-not (= :bvar (nth i 0))
              (fail! g (str "the index " (pp ctx i) " of " xname "'s type is not a variable; generalize it first"))))
        ipos (mapv pos-of idx)
        _ (when-not (= (count ipos) (count (set ipos))) (fail! g (str "two indices of " xname "'s type are one variable")))
        s (reduce min p ipos)                               ; the suffix starts here
        m (- n s)                                           ; its length
        _ (doseq [q params]
            (when (loose-below? q m) (fail! g (str "a parameter of " xname "'s type depends on its indices' context"))))
        ;; the new order of the suffix, by old offset
        head (into (mapv (fn [q] (- q s)) ipos) [(- p s)])
        order (into head (remove (set head) (range m)))
        newpos (zipmap order (range))
        ;; the type at old offset i, in the new order's context
        retype (fn [i]
                 (let [q (get newpos i)
                       ty (nth (nth ctx (+ s i)) 1)]
                   (rename ty (fn [v]
                                (if (< v i)
                                  (let [qj (get newpos (- (- i 1) v))]
                                    (when (>= qj q)
                                      (fail! g (str "cannot take " xname " apart: " (nth (nth ctx (+ s i)) 0)
                                                    " comes before it and is needed after")))
                                    (- (- q 1) qj))
                                  (+ q (- v i))))
                           0)))
        tele (mapv (fn [q] (let [i (nth order q)] [(nth (nth ctx (+ s i)) 0) (retype i)])) (range m))
        target' (rename (:target g) (fn [v] (if (< v m) (- (- m 1) (get newpos (- (- m 1) v))) v)) 0)
        ctx0 (subvec ctx 0 s)
        nh (inc ni)
        mhead (subvec tele 0 nh)
        mrest (subvec tele nh)
        mbody (pi-ctx mrest target')
        ctx-h (into ctx0 mhead)
        l (let [w (k/whnf env ctx-h (k/infer env ctx-h mbody))]
            (when-not (= :sort (nth w 0)) (fail! g "the target is not a type"))
            (nth w 1))
        motive (lam-ctx mhead mbody)
        rd (k/decl env (str (:name ia) ".rec"))
        large? (= (count (:levels rd)) (inc (count (:levels ia))))
        _ (when (and (not large?) (not (k/level-equiv? l [:zero])))
            (fail! g (str (:name ia) " eliminates into Prop only, and the target is not a proposition")))
        rlevels (if large? (into [l] (:levels ia)) (:levels ia))
        params0 (mapv (fn [q] (k/lift q (- m))) params)
        all (:all d)
        ;; the recursor's type over the parameters, then over each motive
        rty (reduce (fn [t q] (k/instantiate (nth t 3) q))
                    (k/inst-levels (:type rd) (zipmap (:levels rd) rlevels))
                    params0)
        ;; a type of the block other than x's gets the motive λ …, PUnit
        trivial (fn [mty]
                  (loop [t mty bs []]
                    (if (= :pi (nth t 0))
                      (recur (nth t 3) (conj bs [(nth t 1) (nth t 2)]))
                      (lam-ctx bs [:const "PUnit" [l]]))))
        [rty motives] (loop [t rty i 0 ms []]
                        (if (< i (count all))
                          (let [mo (if (= (nth all i) (:name ia)) motive (trivial (nth t 2)))]
                            (recur (k/instantiate (nth t 3) mo) (inc i) (conj ms mo)))
                          [t ms]))
        ;; one minor premise a constructor of the block, in the recursor's order
        ctor-names (vec (mapcat (fn [tn] (:ctors (k/decl env tn))) all))
        own (set (:ctors d))
        [ps minors goals]
        (loop [ps ps t rty j 0 minors [] goals []]
          (if (< j (count ctor-names))
            (let [cname (nth ctor-names j)
                  mt (beta-tele (nth t 2))]
              (if-not (contains? own cname)
                ;; another type's constructor: its motive is PUnit
                (let [minor (loop [t mt bs []]
                              (if (= :pi (nth t 0))
                                (recur (nth t 3) (conj bs [(nth t 1) (nth t 2)]))
                                (lam-ctx bs [:const "PUnit.unit" [l]])))]
                  (recur ps (k/instantiate (nth t 3) minor) (inc j) (conj minors minor) goals))
                (let [nf (:fields (k/decl env cname))
                      given (names-of cname)
                      ;; the minor premise as the recursor states it, its motive not yet applied: Π fields ihs, (motive
                      ;; …). Its binders are exactly the fields and the hypotheses of induction
                      nfi (loop [t (nth t 2) i 0] (if (= :pi (nth t 0)) (recur (nth t 3) (inc i)) i))
                      ;; the binders of the minor premise once the motive is applied: those, then the rest. A target
                      ;; that is itself a function type keeps its own binders
                      [bs body] (loop [t mt i 0 bs []]
                                  (if (and (= :pi (nth t 0)) (< i (+ nfi (count mrest))))
                                    (recur (nth t 3) (inc i) (conj bs [(nth t 1) (nth t 2)]))
                                    [bs t]))
                      nih (- nfi nf)
                      short (let [pre (str (:name ia) ".")] (if (str/starts-with? cname pre) (subs cname (count pre)) cname))
                      named (vec (map-indexed
                                  (fn [i [nm ty]]
                                    (let [gn (when (and (some? given) (< i (count given))) (str (nth given i)))]
                                      [(cond (and (some? gn) (not= "_" gn)) gn
                                             (and (>= i nf) (< i (+ nf nih)) (not ih?)) (str nm "✝")
                                             :else nm)
                                       ty]))
                                  bs))
                      [ps g2] (new-goal ps (into ctx0 named) body short)
                      minor (lam-ctx named (occ g2))]
                  (recur ps (k/instantiate (nth t 3) minor) (inc j) (conj minors minor) (conj goals g2)))))
            [ps minors goals]))
        up (fn [t] (k/lift t m))
        args (mapv (fn [q] [:bvar (- (- m 1) (nth order q))]) (range m))
        proof (k/mk-app [:const (str (:name ia) ".rec") rlevels]
                        (concat (map up params0) (map up motives) (map up minors) args))]
    [(assign ps g proof) goals]))

(defn- t-elim [ih?]
  (fn [ps g [x & clauses]]
    (let [;; a clause's head is a constructor's name; `nil` reads as the value nil, and names List.nil
          by-name (into {} (map (fn [c] [(if (nil? (first c)) "nil" (str (first c))) c]) clauses))
          ia (ind-app ps g (nth (hyp g x) 2))
          full (fn [cname]
                 (let [pre (str (:name ia) ".")]
                   (or (get by-name cname)
                       (get by-name (if (str/starts-with? cname pre) (subs cname (count pre)) cname)))))
          names-of (fn [cname] (let [c (full cname)] (when (and (some? c) (vector? (second c))) (second c))))
          [ps goals] (elim ps g x ih? names-of)
          known (set (concat (:ctors (:decl ia))
                             (map (fn [c] (let [pre (str (:name ia) ".")] (subs c (count pre)))) (:ctors (:decl ia)))))]
      (doseq [c (keys by-name)]
        (when-not (contains? known c) (fail! g (str c " is not a constructor of " (:name ia)))))
      (if (empty? clauses)
        (push-goals ps goals)
        ;; each clause's tactics close its case; a case with no clause stays open
        (let [rest-goals (:goals ps)
              [ps open]
              (reduce (fn [[ps open] g2]
                        (let [c (full (str (:name ia) "." (:tag g2)))
                              tacs (when (some? c) (if (vector? (second c)) (drop 2 c) (rest c)))]
                          (if (nil? c)
                            [ps (conj open g2)]
                            (let [ps (run-tactics (assoc ps :goals [g2]) tacs)]
                              (when (seq (:goals ps))
                                (fail! (first (:goals ps)) (str "case " (:tag g2) ": its tactics leave a goal open")))
                              [ps open]))))
                      [ps []] goals)]
          (assoc ps :goals (into (vec open) rest-goals)))))))

(defn- t-subst
  "h : a = x or h : x = a, x a variable: x is replaced by a everywhere"
  [ps g [h]]
  (let [[_ hv hT] (hyp g h)
        e (eq-parts ps g hT)
        _ (when (nil? e) (fail! g (str "subst: " h " is not an equation")))]
    (cond
      ;; h : a = x — x is the index of h's type: take h apart
      (= :bvar (nth (:rhs e) 0))
      (let [[ps goals] (elim ps g h false (fn [_] nil))] (push-goals ps goals))
      ;; h : x = a — turn it round first
      (= :bvar (nth (:lhs e) 0))
      (let [T (eq-term (:level e) (:type e) (:rhs e) (:lhs e))
            nm (str h)
            [ps g2] (new-goal ps (conj (:ctx g) [nm T]) (k/lift (:target g) 1) (:tag g))
            ps (assign ps g [:app [:lam nm T (occ g2) :default] (eq-symm (:level e) (:type e) (:lhs e) (:rhs e) hv)])
            [ps goals] (elim ps g2 nm false (fn [_] nil))]
        (push-goals ps goals))
      :else (fail! g (str "subst: neither side of " h " is a variable")))))

(defn- t-generalize
  "(generalize e x): the target T[e] becomes T[x] under a new variable x; with :eq h, also h : e = x"
  [ps g args]
  (let [[[x nm] o] (kw-opts args)
        _ (when (or (nil? x) (nil? nm)) (fail! g "generalize: (generalize e x) or (generalize e x :eq h)"))
        [et eT] (elab ps g x)
        [P found?] (abstract (:target g) et 0)
        _ (when-not found? (fail! g (str "generalize: no occurrence of " (pp (:ctx g) et))))
        nm (str nm)
        h (:eq o)]
    (if (nil? h)
      (let [[ps g2] (new-goal ps (conj (:ctx g) [nm eT]) P (:tag g))]
        (push-goals (assign ps g [:app [:lam nm eT (occ g2) :default] et]) [g2]))
      (let [l (sort-level ps g eT)
            hT (eq-term l (k/lift eT 1) (k/lift et 1) [:bvar 0])
            [ps g2] (new-goal ps (conj (:ctx g) [nm eT] [(str h) hT]) (k/lift P 1) (:tag g))]
        (push-goals (assign ps g (k/mk-app [:lam nm eT [:lam (str h) hT (occ g2) :default] :default]
                                           [et (k/mk-app [:const "Eq.refl" [l]] [eT et])]))
                    [g2])))))

(defn- ctor-app
  "{:ctor name :args [params and fields]} of t when its weak head normal form is a constructor applied, else nil"
  [ps g t]
  (let [w (whnf ps g t)]
    (if (= :nat (nth w 0))
      (if (zero? (nth w 1))
        {:ctor "Nat.zero" :args []}
        {:ctor "Nat.succ" :args [[:nat (dec (nth w 1))]]})
      (let [f (k/app-fn w)
            d (when (= :const (nth f 0)) (k/decl (:env ps) (nth f 1)))]
        (when (= :ctor (:kind d)) {:ctor (nth f 1) :args (vec (k/app-args w))})))))

(defn- rec-const
  "the function I.rec params motives minors indices, a term of g's context that waits for a value of the inductive
   type `ia` names: every motive is λ …, R (R : Sort l, a term of g's context), and the minor premise of constructor
   c is λ binders, (minor-of c binders), binders being its fields and then their hypotheses of induction"
  [ps g ia l R minor-of]
  (let [env (:env ps)
        d (:decl ia)
        np (:params d)
        params (subvec (:args ia) 0 np)
        idx (subvec (:args ia) np)
        rd (k/decl env (str (:name ia) ".rec"))
        _ (when-not (= (count (:levels rd)) (inc (count (:levels ia))))
            (fail! g (str (:name ia) " eliminates into Prop only")))
        rlevels (into [l] (:levels ia))
        rty (reduce (fn [t q] (k/instantiate (nth t 3) q))
                    (k/inst-levels (:type rd) (zipmap (:levels rd) rlevels))
                    params)
        ;; λ over the binders of the telescope t, the body a function of the binders. The telescope is read as it
        ;; stands: a minor premise ends in its motive applied, which is no binder even where R is a function type
        under (fn [t body-of]
                (loop [t t bs []]
                  (if (= :pi (nth t 0))
                    (recur (nth t 3) (conj bs [(nth t 1) (nth t 2)]))
                    (lam-ctx bs (body-of bs)))))
        all (:all d)
        [rty motives] (loop [t rty i 0 ms []]
                        (if (< i (count all))
                          (let [mo (under (nth t 2) (fn [bs] (k/lift R (count bs))))]
                            (recur (k/instantiate (nth t 3) mo) (inc i) (conj ms mo)))
                          [t ms]))
        ctor-names (vec (mapcat (fn [tn] (:ctors (k/decl env tn))) all))
        minors (loop [t rty j 0 ms []]
                 (if (< j (count ctor-names))
                   (let [mi (under (nth t 2) (fn [bs] (minor-of (nth ctor-names j) bs)))]
                     (recur (k/instantiate (nth t 3) mi) (inc j) (conj ms mi)))
                   ms))]
    (k/mk-app [:const (str (:name ia) ".rec") rlevels] (concat params motives minors idx))))

(defn- eq-sides
  "h : a = b read as two constructors applied: {:hv :e :ia :ca :cb}"
  [ps g h what]
  (let [[_ hv hT] (hyp g h)
        e (eq-parts ps g hT)
        _ (when (nil? e) (fail! g (str what ": " h " is not an equation")))
        ca (ctor-app ps g (:lhs e))
        cb (ctor-app ps g (:rhs e))
        _ (when (or (nil? ca) (nil? cb)) (fail! g (str what ": a side of " h " is not a constructor applied")))
        ia (ind-app ps g (:type e))
        _ (when (nil? ia) (fail! g (str what ": the type of " h "'s sides is not inductive")))]
    {:hv hv :e e :ia ia :ca ca :cb cb}))

(defn- transport
  "from hv : lhs = rhs and q : (F lhs)-shaped fact Q lhs, a proof of Q rhs, where Q y is the proposition (body y):
   Eq.rec.{0,l} A lhs (λ y _, Q y) q rhs hv. `body` is given the variable y under two binders"
  [e hv body q]
  (let [l (:level e) A (:type e)]
    (k/mk-app [:const "Eq.rec" [[:zero] l]]
              [A (:lhs e)
               [:lam "y" A [:lam "_" (eq-term l (k/lift A 1) (k/lift (:lhs e) 1) [:bvar 0]) (body [:bvar 1]) :default]
                :default]
               q (:rhs e) hv])))

(defn- t-discriminate
  "h : C a… = D b…, two different constructors: the goal is closed. The proof carries True along h through the
   function that is True at C and False at every other constructor"
  [ps g [h]]
  (let [r (eq-sides ps g h "discriminate")
        hv (:hv r) e (:e r) ia (:ia r) ca (:ca r) cb (:cb r)
        _ (when (= (:ctor ca) (:ctor cb))
            (fail! g (str "discriminate: both sides of " h " are the constructor " (:ctor ca))))
        tru [:const "True" []]
        fls [:const "False" []]
        F (rec-const ps g ia [:succ [:zero]] [:sort [:zero]] (fn [c _] (if (= c (:ctor ca)) tru fls)))
        pf (transport e hv (fn [y] [:app (k/lift F 2) y]) [:const "True.intro" []])
        l (sort-level ps g (:target g))]
    (assign ps g (k/mk-app [:const "False.rec" [l]] [[:lam "_" fls (k/lift (:target g) 1) :default] pf]))))

(defn- t-injection
  "h : C a… = C b…: a hypothesis a_i = b_i for each field, named by the words after h (`_`: none for that field;
   a field with no word is named h.i). The proof of the i-th carries a_i = a_i along h through the function that
   answers field i at C and a_i at every other constructor"
  [ps g [h & names]]
  (let [r (eq-sides ps g h "injection")
        hv (:hv r) e (:e r) ia (:ia r) ca (:ca r) cb (:cb r)
        _ (when-not (= (:ctor ca) (:ctor cb))
            (fail! g (str "injection: the sides of " h " are two constructors; use (discriminate " h ")")))
        np (:params (:decl ia))
        fa (subvec (:args ca) np)
        fb (subvec (:args cb) np)
        names (vec names)
        wanted (remove (fn [i] (= "_" (str (nth names i nil)))) (range (count fa)))
        hs (mapv (fn [i]
                   (let [a (nth fa i) b (nth fb i)
                         F (k/infer (:env ps) (:ctx g) a)
                         lF (sort-level ps g F)
                         proj (rec-const ps g ia lF F
                                         (fn [c bs]
                                           (let [n (count bs)]
                                             (if (= c (:ctor ca))
                                               (do (when (loose-below? (nth (nth bs i) 1) i)
                                                     (fail! g (str "injection: the type of field " i " of " c
                                                                   " depends on the fields before it")))
                                                   [:bvar (- (- n 1) i)])
                                               (k/lift a n)))))
                         pf (transport e hv
                                       (fn [y] (eq-term lF (k/lift F 2) (k/lift a 2) [:app (k/lift proj 2) y]))
                                       (k/mk-app [:const "Eq.refl" [lF]] [F a]))]
                     [(if (< i (count names)) (str (nth names i)) (str h "." i)) (eq-term lF F a b) pf]))
                 wanted)
        k (count hs)
        named (vec (map-indexed (fn [j [nm T _]] [nm (k/lift T j)]) hs))
        [ps g2] (new-goal ps (into (:ctx g) named) (k/lift (:target g) k) (:tag g))]
    (push-goals (assign ps g (k/mk-app (lam-ctx named (occ g2)) (map (fn [[_ _ pf]] pf) hs))) [g2])))

(defn- t-revert [ps g names]
  (reduce
   (fn [ps nm]
     (let [g (first (:goals ps))
           ps (update ps :goals (fn [gs] (vec (rest gs))))
           ctx (:ctx g) n (count ctx)
           [p _ _] (hyp g nm)
           tail (subvec ctx p)
           T (pi-ctx tail (:target g))
           [ps g2] (new-goal ps (subvec ctx 0 p) T (:tag g))
           ;; g2 stands under the first p entries; it is applied to the reverted ones
           body (k/mk-app (k/mk-app [:const (:id g2) []] (mapv (fn [i] [:bvar (- (- n 1) i)]) (range p)))
                          (mapv (fn [i] [:bvar (- (- n 1) i)]) (range p n)))]
       (push-goals (assign ps g body) [g2])))
   (push-goals ps [g]) names))

(defn- t-clear [ps g names]
  (reduce
   (fn [ps nm]
     (let [g (first (:goals ps))
           ps (update ps :goals (fn [gs] (vec (rest gs))))
           ctx (:ctx g) n (count ctx)
           [p _ _] (hyp g nm)
           after (subvec ctx (inc p))
           k-after (count after)
           _ (doseq [[i [hn ty]] (map-indexed vector after)]
               (when (k/has-loose-bvar? ty i) (fail! g (str "clear: " hn " depends on " nm))))
           _ (when (k/has-loose-bvar? (:target g) k-after) (fail! g (str "clear: the target depends on " nm)))
           ctx2 (into (subvec ctx 0 p) (map-indexed (fn [i [hn ty]] [hn (k/lift ty -1 i)]) after))
           [ps g2] (new-goal ps ctx2 (k/lift (:target g) -1 k-after) (:tag g))
           body (k/mk-app [:const (:id g2) []]
                          (mapv (fn [i] [:bvar (- (- n 1) i)]) (remove (fn [i] (= i p)) (range n))))]
       (push-goals (assign ps g body) [g2])))
   (push-goals ps [g]) names))

(defn- t-specialize [ps g [h & args]]
  (let [[t T] (elab ps g (cons h args))
        nm (str h)
        [ps g2] (new-goal ps (conj (:ctx g) [nm T]) (k/lift (:target g) 1) (:tag g))]
    (push-goals (assign ps g [:app [:lam nm T (occ g2) :default] t]) [g2])))

(def sorry-decl
  "Lean's sorryAx: axiom sorryAx.{u} (α : Sort u) (synthetic : Bool) : α"
  {:kind :axiom :name "sorryAx" :levels ["u"]
   :type [:pi "α" [:sort [:param "u"]] [:pi "synthetic" [:const "Bool" []] [:bvar 1] :default] :default]})

(defn- t-admit [ps g _]
  (let [ps (if (some? (k/decl (:env ps) "sorryAx"))
             ps
             (let [r (k/add-decl (:env ps) sorry-decl)]
               (when (some? (:error r)) (fail! g (str "admit: " (pr-str (:error r)))))
               (assoc ps :env (:env r))))
        l (sort-level ps g (:target g))]
    (assign ps g (k/mk-app [:const "sorryAx" [l]] [(:target g) [:const "Bool.false" []]]))))

;; ── running a script ─────────────────────────────────────────────────────────────────────────────────────────────────

(declare run-tactic)

(defn- on-first
  "ps after f takes the first goal"
  [ps f args what]
  (let [gs (:goals ps)]
    (when (empty? gs) (fail! (str what ": no goal is left")))
    (f (assoc ps :goals (vec (rest gs))) (first gs) args)))

(defn- attempt [ps x] (try (run-tactic ps x) (catch :default e (if (:vsm/tactic (ex-data e)) nil (if (:vsm/elab (ex-data e)) nil (throw e))))))

(defn- run-tactic [ps x]
  (let [x (if (symbol? x) (list x) x)
        w (str (first x))
        args (vec (rest x))
        t1 (fn [f] (on-first ps f args w))]
    (case w
      "intro" (t1 t-intro)
      "intros" (t1 t-intros)
      "exact" (t1 t-exact)
      "apply" (t1 t-apply)
      "rfl" (t1 t-rfl)
      "constructor" (on-first ps (fn [ps g _] (t-ctor ps g nil)) args w)
      "left" (on-first ps (fn [ps g _] (t-ctor ps g 0)) args w)
      "right" (on-first ps (fn [ps g _] (t-ctor ps g 1)) args w)
      "exists" (t1 t-exists)
      "exfalso" (t1 t-exfalso)
      "assumption" (t1 t-assumption)
      "contradiction" (t1 t-contradiction)
      "trivial" (or (some (fn [t] (attempt ps t)) ['(rfl) '(assumption) '(exact True.intro) '(contradiction)])
                    (fail! (first (:goals ps)) "trivial: neither rfl, an assumption, True.intro nor a contradiction"))
      "have" (t1 t-have)
      ("show" "change") (t1 t-show)
      "unfold" (t1 t-unfold)
      "whnf" (t1 t-whnf)
      "norm" (t1 t-norm)
      "simp" (t1 t-simp)
      "rw" (t1 t-rw)
      "symm" (t1 t-symm)
      "subst" (t1 t-subst)
      "cases" (t1 (t-elim false))
      "induction" (t1 (t-elim true))
      "generalize" (t1 t-generalize)
      "discriminate" (t1 t-discriminate)
      "injection" (t1 t-injection)
      "revert" (t1 t-revert)
      "clear" (t1 t-clear)
      "specialize" (t1 t-specialize)
      "admit" (t1 t-admit)
      "skip" ps
      "seq" (run-tactics ps args)
      "try" (or (attempt ps (cons 'seq args)) ps)
      "first" (or (some (fn [t] (attempt ps t)) args)
                  (fail! (first (:goals ps)) "first: every alternative failed"))
      "repeat" (loop [ps ps i 0]
                 (let [r (when (and (seq (:goals ps)) (< i 1000)) (attempt ps (cons 'seq args)))]
                   (if (or (nil? r) (= (:n r) (:n ps))) ps (recur r (inc i)))))
      "all" (let [gs (:goals ps)]
              (reduce (fn [ps g]
                        (let [r (run-tactics (assoc ps :goals [g]) args)]
                          (assoc r :goals (into (:goals ps) (:goals r)))))
                      (assoc ps :goals []) gs))
      "next" (let [gs (:goals ps)
                   _ (when (empty? gs) (fail! "next: no goal is left"))
                   r (run-tactics (assoc ps :goals [(first gs)]) args)]
               (when (seq (:goals r)) (fail! (first (:goals r)) "next: its tactics leave a goal open"))
               (assoc r :goals (vec (rest gs))))
      (fail! (str "unknown tactic " w)))))

(defn- run-tactics [ps xs] (reduce run-tactic ps xs))

(defn- start [env stmt opts]
  (let [ps {:env env :n 0 :sol {} :goals [] :opts opts}
        [ps g] (new-goal ps [] stmt nil)]
    [(assoc ps :goals [g]) g]))

(defn proof-term
  "{:env :term}: the closed proof term the script builds for the statement (env may have gained sorryAx); throws,
   with the goal, where a tactic fails or a goal is left open"
  [env stmt tactics opts]
  (let [[ps g] (start env stmt opts)
        ps (run-tactics ps tactics)]
    (when (seq (:goals ps))
      (fail! (first (:goals ps)) (str (count (:goals ps)) " goal(s) left open; the first:")))
    {:env (:env ps) :term (resolve-term (:sol ps) (atom {}) [:const (:id g) []])}))

(defn prove
  "env with the theorem `name` : statement, proved by the tactic script and checked by the kernel: {:env env'}, or
   {:error {:reason :decl :detail}}"
  ([env name stmt tactics] (prove env name stmt tactics {}))
  ([env name stmt tactics opts]
   (let [r (try (proof-term env stmt tactics opts)
                (catch :default e
                  (if (or (:vsm/tactic (ex-data e)) (:vsm/elab (ex-data e)))
                    {:error {:reason :tactic :decl name :detail (ex-message e)}}
                    (throw e))))]
     (if (some? (:error r))
       r
       (k/add-decl (:env r) {:kind :theorem :name name :levels (mapv str (:levels opts)) :type stmt :value (:term r)})))))

(defn- declare-theorem
  "(theorem name {:levels [u]}? [binders] statement tactic …): the surface's declaration word"
  [env x opts0]
  (let [[_ nm & more] x
        [opts more] (if (map? (first more)) [(first more) (rest more)] [{} more])
        [bv tf & tactics] more
        opts (merge opts0 opts)
        stmt (if (empty? bv) (surf/elab-type env tf opts) (surf/elab-type env (list 'forall bv tf) opts))
        r (prove env (str nm) stmt (concat (when (seq bv) [(cons 'intro (map first (partition-all 2 (remove (fn [w] (= :implicit w)) bv))))])
                                           tactics)
                 opts)]
    (when (some? (:error r))
      (throw (ex-info (str "vs.vsm.tactic: theorem " nm ": " (name (:reason (:error r))) ": " (:detail (:error r)))
                      {:vsm/elab true :vsm/kernel (:error r) :form (list 'theorem nm)})))
    (:env r)))

(def handlers
  "the declaration words this namespace adds to vs.vsm.surface/run-decls"
  {"theorem" declare-theorem})
