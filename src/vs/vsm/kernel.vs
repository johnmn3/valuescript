(ns vs.vsm.kernel
  "vs.vsm.kernel — the proof checker of VsM (docs/type-system/U6-vsm-model.md §2.2): a small kernel for a subset of the
   Calculus of Inductive Constructions whose terms are Lean 4's, so `vs recheck` hands Lean's own kernel the objects
   this one accepted. THE TRUST BASE: everything above it (the surface, the tactics, the runner, the translator) is
   checked by it or tested against it.

   Terms, plain data:
     [:bvar i]                  a bound variable, by de Bruijn index
     [:sort l]
     [:const name levels]
     [:app f a]
     [:lam name type body bi]   bi: :default :implicit :inst-implicit :strict-implicit
     [:pi name type body bi]
     [:let name type value body]
     [:nat n]                   a natural literal
   Levels: [:zero] [:succ l] [:max a b] [:imax a b] [:param name].
   A free variable ([:fvar id]) exists only inside the checker, as a local it makes while it checks. There are no
   metavariables, no mdata, no proj, no quotients, no nested inductives.

   The rules are Lean 4's kernel's (the reference read beside this file: replikativ/ansatz 1611f9a src-java/ansatz/
   kernel, a port of Lean's type_checker.cpp / inductive.cpp / level.cpp), less what the subset leaves out, so every
   declaration accepted here is one Lean accepts:
   - reduction: beta, delta (definitions, never theorems), iota (a recursor on a constructor; under a recursor with K,
     on any proof whose type is the constructor's), zeta, eta for functions, and the Nat literal extension for Nat.succ
     and Nat.add/sub/mul/div/mod/beq/ble. Not here, so some terms Lean accepts are refused: eta for structures;
   - definitional equality: Lean's is_def_eq (lazy delta by definitional height, proof irrelevance, eta);
   - inductive declarations (one type or a mutual block, parameters and indices): strict positivity, the universe
     constraints, the recursor and its rules generated as inductive.cpp generates them, large elimination out of Prop
     restricted as Lean restricts it. A nested occurrence is refused by name.

   THE NAT EXTENSION IS CHECKED, NOT ASSUMED. A literal's arithmetic is computed natively only for the names of
   `reserved`, and a declaration under one of those names is accepted only when it is this file's own term for it
   (reserved-decl): Nat and Bool as Lean declares them, each accelerated function its fixed definition by Nat.rec.

   Interface: empty-env · add-decl · infer · whnf · defeq? · axioms-of, the readers ctors · mutual-group · fields ·
   decl · decl-names, and the term utilities the layers above share (lift, instantiate, mk-app, app-fn, app-args, …).
   infer / whnf / defeq? take closed terms, or a term in a context: a vector of [name type] whose types and the term
   name earlier entries by de Bruijn index (the innermost entry is index 0)."
  (:require [clojure.string :as str]))

;; ── refusals ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- fail
  "refuse: an ex-info whose data carries the reason keyword add-decl answers"
  [reason & detail]
  (throw (ex-info (str (name reason) ": " (apply str detail)) {:vsm/reason reason})))

(defn show
  "a term as text, abbreviated past depth d (for a refusal's detail)"
  ([t] (show t 5))
  ([t d]
   (if (zero? d)
     "…"
     (case (nth t 0)
       :bvar (str "#" (nth t 1))
       :fvar (str "?" (nth t 1))
       :sort (str "Sort " (pr-str (nth t 1)))
       :const (nth t 1)
       :nat (str (nth t 1))
       :app (str "(" (show (nth t 1) d) " " (show (nth t 2) (dec d)) ")")
       :lam (str "(fun " (nth t 1) " : " (show (nth t 2) (dec d)) " => " (show (nth t 3) (dec d)) ")")
       :pi (str "(" (nth t 1) " : " (show (nth t 2) (dec d)) ") -> " (show (nth t 3) (dec d)))
       :let (str "(let " (nth t 1) " := " (show (nth t 3) (dec d)) "; " (show (nth t 4) (dec d)) ")")
       (pr-str t)))))

;; ── levels (Lean's level.cpp) ────────────────────────────────────────────────────────────────────────────────────────

(def lzero [:zero])
(defn lsucc [l] [:succ l])

(defn- l-off
  "[base k]: l is succ^k base, base not a succ"
  [l]
  (loop [l l k 0] (if (= :succ (nth l 0)) (recur (nth l 1) (inc k)) [l k])))

(defn- l-succ-n [l k] (loop [l l k k] (if (pos? k) (recur [:succ l] (dec k)) l)))

(defn- l-explicit
  "k when l is succ^k zero, else -1"
  [l]
  (let [[b k] (l-off l)] (if (= :zero (nth b 0)) k -1)))

(defn- l-never-zero? [l]
  (case (nth l 0)
    :succ true
    :max (or (l-never-zero? (nth l 1)) (l-never-zero? (nth l 2)))
    :imax (l-never-zero? (nth l 2))
    false))

(defn lmax
  "mk_max: the local simplifications Lean makes at construction"
  [a b]
  (let [ka (l-explicit a) kb (l-explicit b)]
    (cond (and (>= ka 0) (>= kb 0)) (if (>= ka kb) a b)
          (= a b) a
          (= :zero (nth a 0)) b
          (= :zero (nth b 0)) a
          (and (= :max (nth b 0)) (or (= (nth b 1) a) (= (nth b 2) a))) b
          (and (= :max (nth a 0)) (or (= (nth a 1) b) (= (nth a 2) b))) a
          :else (let [[ba oa] (l-off a) [bb ob] (l-off b)]
                  (if (= ba bb) (if (> oa ob) a b) [:max a b])))))

(defn limax
  "mk_imax"
  [a b]
  (cond (l-never-zero? b) (lmax a b)
        (= :zero (nth b 0)) b
        (= :zero (nth a 0)) b
        (= a [:succ [:zero]]) b
        (= a b) a
        :else [:imax a b]))

(def ^:private l-kind {:zero 0 :succ 1 :max 2 :imax 3 :param 4})

(defn- l-norm-cmp
  "is_norm_lt as a comparator: by base (kind, then identity), then by offset"
  [a b]
  (let [[la ka] (l-off a) [lb kb] (l-off b)]
    (if (= la lb)
      (compare ka kb)
      (let [ta (nth la 0) tb (nth lb 0)]
        (cond (not= ta tb) (compare (get l-kind ta) (get l-kind tb))
              (= ta :param) (compare (nth la 1) (nth lb 1))
              (or (= ta :max) (= ta :imax)) (if (= (nth la 1) (nth lb 1))
                                              (l-norm-cmp (nth la 2) (nth lb 2))
                                              (l-norm-cmp (nth la 1) (nth lb 1)))
              :else 0)))))

(defn- l-max-parts [l acc]
  (if (= :max (nth l 0)) (l-max-parts (nth l 2) (l-max-parts (nth l 1) acc)) (conj acc l)))

(defn level-normalize
  "Lean's normalize: offsets pushed inward, max arguments flattened, sorted, deduplicated"
  [l]
  (let [[r k] (l-off l)]
    (case (nth r 0)
      :imax (l-succ-n (limax (level-normalize (nth r 1)) (level-normalize (nth r 2))) k)
      :max (let [args (vec (sort l-norm-cmp
                                 (reduce (fn [acc a] (l-max-parts (level-normalize a) acc)) [] (l-max-parts r []))))
                 n (count args)
                 i0 (if (>= (l-explicit (nth args 0)) 0)
                      (let [i (loop [i 0] (if (and (< (inc i) n) (>= (l-explicit (nth args (inc i))) 0)) (recur (inc i)) i))
                            ek (nth (l-off (nth args i)) 1)
                            j (loop [j (inc i)] (if (and (< j n) (< (nth (l-off (nth args j)) 1) ek)) (recur (inc j)) j))]
                        ;; the explicit universe is subsumed by a succ^k'(l) with k' >= k
                        (if (< j n) (inc i) i))
                      0)
                 rargs (loop [i (inc i0) out [(nth args i0)] prev (l-off (nth args i0))]
                         (if (< i n)
                           (let [cur (l-off (nth args i))]
                             (if (= (nth prev 0) (nth cur 0))
                               (if (< (nth prev 1) (nth cur 1))
                                 (recur (inc i) (assoc out (dec (count out)) (nth args i)) cur)
                                 (recur (inc i) out prev))
                               (recur (inc i) (conj out (nth args i)) cur)))
                           out))]
             (loop [a (- (count rargs) 2) out (l-succ-n (peek rargs) k)]
               (if (>= a 0) (recur (dec a) (lmax (l-succ-n (nth rargs a) k) out)) out)))
      l)))

(declare level-geq?)

(defn- l-geq-core [a b]
  (cond (or (= a b) (= :zero (nth b 0))) true
        (= :max (nth b 0)) (and (level-geq? a (nth b 1)) (level-geq? a (nth b 2)))
        (and (= :max (nth a 0)) (or (level-geq? (nth a 1) b) (level-geq? (nth a 2) b))) true
        (= :imax (nth b 0)) (and (level-geq? a (nth b 1)) (level-geq? a (nth b 2)))
        (= :imax (nth a 0)) (level-geq? (nth a 2) b)
        :else (let [[ba ka] (l-off a) [bb kb] (l-off b)]
                (cond (or (= ba bb) (= :zero (nth bb 0))) (>= ka kb)
                      (and (= ka kb) (pos? ka)) (level-geq? ba bb)
                      :else false))))

(defn level-geq?
  "is_geq: a >= b for every assignment, decided on the normal forms"
  [a b]
  (l-geq-core (level-normalize a) (level-normalize b)))

(defn level-equiv?
  "is_equivalent: equal, or equal after normalization"
  [a b]
  (or (= a b) (= (level-normalize a) (level-normalize b))))

(defn- l-zero?
  "normalizes to zero for every assignment"
  [l]
  (case (nth l 0)
    :zero true
    :max (and (l-zero? (nth l 1)) (l-zero? (nth l 2)))
    :imax (l-zero? (nth l 2))
    false))

(defn- l-inst
  "l with its parameters replaced by the map m"
  [l m]
  (case (nth l 0)
    :zero l
    :succ [:succ (l-inst (nth l 1) m)]
    :max (lmax (l-inst (nth l 1) m) (l-inst (nth l 2) m))
    :imax (limax (l-inst (nth l 1) m) (l-inst (nth l 2) m))
    :param (let [v (get m (nth l 1))] (if (nil? v) l v))
    (fail :bad-level (pr-str l))))

(defn- l-params
  "the parameter names of l, added to acc"
  [l acc]
  (case (nth l 0)
    :zero acc
    :succ (l-params (nth l 1) acc)
    (:max :imax) (l-params (nth l 2) (l-params (nth l 1) acc))
    :param (conj acc (nth l 1))
    (fail :bad-level (pr-str l))))

(defn- levels-equiv? [as bs]
  (and (= (count as) (count bs))
       (loop [i 0] (cond (= i (count as)) true
                         (level-equiv? (nth as i) (nth bs i)) (recur (inc i))
                         :else false))))

;; ── terms ────────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn app-fn
  "the head of an application spine"
  [t]
  (loop [t t] (if (= :app (nth t 0)) (recur (nth t 1)) t)))

(defn app-args
  "the arguments of an application spine, first to last"
  [t]
  (loop [t t acc ()] (if (= :app (nth t 0)) (recur (nth t 1) (cons (nth t 2) acc)) (vec acc))))

(defn mk-app
  "f applied to args, left to right"
  [f args]
  (reduce (fn [acc a] [:app acc a]) f args))

(defn bi-of
  "a binder's info (:default when the term leaves it out)"
  [t]
  (if (> (count t) 4) (nth t 4) :default))

(defn lift
  "t with every loose bound variable (index >= d) raised by n"
  ([t n] (lift t n 0))
  ([t n d]
   (if (zero? n)
     t
     (case (nth t 0)
       :bvar (if (< (nth t 1) d) t [:bvar (+ (nth t 1) n)])
       :app (let [f (nth t 1) a (nth t 2) f2 (lift f n d) a2 (lift a n d)]
              (if (and (identical? f f2) (identical? a a2)) t [:app f2 a2]))
       (:lam :pi) (let [ty (nth t 2) b (nth t 3) ty2 (lift ty n d) b2 (lift b n (inc d))]
                    (if (and (identical? ty ty2) (identical? b b2)) t (assoc (assoc t 2 ty2) 3 b2)))
       :let (let [ty (nth t 2) v (nth t 3) b (nth t 4) ty2 (lift ty n d) v2 (lift v n d) b2 (lift b n (inc d))]
              (if (and (identical? ty ty2) (identical? v v2) (identical? b b2)) t [:let (nth t 1) ty2 v2 b2]))
       t))))

(defn instantiate
  "body with its bound variable d replaced by x (x raised as it goes under binders) and every looser one lowered by
   one: the beta step over terms that may themselves hold loose bound variables"
  ([body x] (instantiate body x 0))
  ([t x d]
   (case (nth t 0)
     :bvar (let [i (nth t 1)] (cond (< i d) t (= i d) (lift x d) :else [:bvar (dec i)]))
     :app (let [f (nth t 1) a (nth t 2) f2 (instantiate f x d) a2 (instantiate a x d)]
            (if (and (identical? f f2) (identical? a a2)) t [:app f2 a2]))
     (:lam :pi) (let [ty (nth t 2) b (nth t 3) ty2 (instantiate ty x d) b2 (instantiate b x (inc d))]
                  (if (and (identical? ty ty2) (identical? b b2)) t (assoc (assoc t 2 ty2) 3 b2)))
     :let (let [ty (nth t 2) v (nth t 3) b (nth t 4)
                ty2 (instantiate ty x d) v2 (instantiate v x d) b2 (instantiate b x (inc d))]
            (if (and (identical? ty ty2) (identical? v v2) (identical? b b2)) t [:let (nth t 1) ty2 v2 b2]))
     t)))

(defn- inst*
  "t with its loose bound variables d..d+n-1 replaced by xs, innermost last (bvar d+i becomes xs[n-1-i]) and every
   looser one lowered by n. The xs hold no loose bound variable (they are closed, or hold only locals)."
  [t xs n d]
  (case (nth t 0)
    :bvar (let [i (nth t 1)]
            (cond (< i d) t
                  (< (- i d) n) (nth xs (- (- n 1) (- i d)))
                  :else [:bvar (- i n)]))
    :app (let [f (nth t 1) a (nth t 2) f2 (inst* f xs n d) a2 (inst* a xs n d)]
           (if (and (identical? f f2) (identical? a a2)) t [:app f2 a2]))
    (:lam :pi) (let [ty (nth t 2) b (nth t 3) ty2 (inst* ty xs n d) b2 (inst* b xs n (inc d))]
                 (if (and (identical? ty ty2) (identical? b b2)) t (assoc (assoc t 2 ty2) 3 b2)))
    :let (let [ty (nth t 2) v (nth t 3) b (nth t 4) ty2 (inst* ty xs n d) v2 (inst* v xs n d) b2 (inst* b xs n (inc d))]
           (if (and (identical? ty ty2) (identical? v v2) (identical? b b2)) t [:let (nth t 1) ty2 v2 b2]))
    t))

(defn- inst1 [body x] (inst* body [x] 1 0))
(defn- inst-rev [t xs] (let [n (count xs)] (if (zero? n) t (inst* t xs n 0))))

(defn- abstract*
  "t with each local whose position p in pos is below n replaced by the bound variable d + n-1-p"
  [t pos n d]
  (case (nth t 0)
    :fvar (let [p (get pos (nth t 1))] (if (and (some? p) (< p n)) [:bvar (+ d (- (- n 1) p))] t))
    :app (let [f (nth t 1) a (nth t 2) f2 (abstract* f pos n d) a2 (abstract* a pos n d)]
           (if (and (identical? f f2) (identical? a a2)) t [:app f2 a2]))
    (:lam :pi) (let [ty (nth t 2) b (nth t 3) ty2 (abstract* ty pos n d) b2 (abstract* b pos n (inc d))]
                 (if (and (identical? ty ty2) (identical? b b2)) t (assoc (assoc t 2 ty2) 3 b2)))
    :let (let [ty (nth t 2) v (nth t 3) b (nth t 4)
               ty2 (abstract* ty pos n d) v2 (abstract* v pos n d) b2 (abstract* b pos n (inc d))]
           (if (and (identical? ty ty2) (identical? v v2) (identical? b b2)) t [:let (nth t 1) ty2 v2 b2]))
    t))

(defn loose?
  "does t hold a bound variable of index >= d that no binder of t binds"
  ([t] (loose? t 0))
  ([t d]
   (case (nth t 0)
     :bvar (>= (nth t 1) d)
     :app (or (loose? (nth t 1) d) (loose? (nth t 2) d))
     (:lam :pi) (or (loose? (nth t 2) d) (loose? (nth t 3) (inc d)))
     :let (or (loose? (nth t 2) d) (loose? (nth t 3) d) (loose? (nth t 4) (inc d)))
     false)))

(defn has-loose-bvar?
  "does the bound variable i occur free in t"
  [t i]
  (case (nth t 0)
    :bvar (= (nth t 1) i)
    :app (or (has-loose-bvar? (nth t 1) i) (has-loose-bvar? (nth t 2) i))
    (:lam :pi) (or (has-loose-bvar? (nth t 2) i) (has-loose-bvar? (nth t 3) (inc i)))
    :let (or (has-loose-bvar? (nth t 2) i) (has-loose-bvar? (nth t 3) i) (has-loose-bvar? (nth t 4) (inc i)))
    false))

(defn- has-fvar? [t]
  (case (nth t 0)
    :fvar true
    :app (or (has-fvar? (nth t 1)) (has-fvar? (nth t 2)))
    (:lam :pi) (or (has-fvar? (nth t 2)) (has-fvar? (nth t 3)))
    :let (or (has-fvar? (nth t 2)) (has-fvar? (nth t 3)) (has-fvar? (nth t 4)))
    false))

(defn aeq?
  "structural equality up to binder names and binder info (Lean's expr ==)"
  [a b]
  (or (identical? a b)
      (let [k (nth a 0)]
        (and (= k (nth b 0))
             (case k
               :bvar (= (nth a 1) (nth b 1))
               :fvar (= (nth a 1) (nth b 1))
               :sort (= (nth a 1) (nth b 1))
               :const (and (= (nth a 1) (nth b 1)) (= (nth a 2) (nth b 2)))
               :nat (= (nth a 1) (nth b 1))
               :app (and (aeq? (nth a 2) (nth b 2)) (aeq? (nth a 1) (nth b 1)))
               (:lam :pi) (and (aeq? (nth a 2) (nth b 2)) (aeq? (nth a 3) (nth b 3)))
               :let (and (aeq? (nth a 2) (nth b 2)) (aeq? (nth a 3) (nth b 3)) (aeq? (nth a 4) (nth b 4)))
               false)))))

(defn inst-levels
  "t with the level parameters of the map m replaced"
  [t m]
  (if (empty? m)
    t
    (case (nth t 0)
      :sort [:sort (l-inst (nth t 1) m)]
      :const (let [ls (nth t 2)] (if (empty? ls) t [:const (nth t 1) (mapv (fn [l] (l-inst l m)) ls)]))
      :app (let [f (nth t 1) a (nth t 2) f2 (inst-levels f m) a2 (inst-levels a m)]
             (if (and (identical? f f2) (identical? a a2)) t [:app f2 a2]))
      (:lam :pi) (let [ty (nth t 2) b (nth t 3) ty2 (inst-levels ty m) b2 (inst-levels b m)]
                   (if (and (identical? ty ty2) (identical? b b2)) t (assoc (assoc t 2 ty2) 3 b2)))
      :let (let [ty (nth t 2) v (nth t 3) b (nth t 4) ty2 (inst-levels ty m) v2 (inst-levels v m) b2 (inst-levels b m)]
             (if (and (identical? ty ty2) (identical? v v2) (identical? b b2)) t [:let (nth t 1) ty2 v2 b2]))
      t)))

(defn consts-of
  "the constant names of t, added to the set acc"
  [t acc]
  (case (nth t 0)
    :const (conj acc (nth t 1))
    :app (consts-of (nth t 2) (consts-of (nth t 1) acc))
    (:lam :pi) (consts-of (nth t 3) (consts-of (nth t 2) acc))
    :let (consts-of (nth t 4) (consts-of (nth t 3) (consts-of (nth t 2) acc)))
    acc))

(defn- term-level-params
  "the level parameter names of t, added to the set acc"
  [t acc]
  (case (nth t 0)
    :sort (l-params (nth t 1) acc)
    :const (reduce (fn [a l] (l-params l a)) acc (nth t 2))
    :app (term-level-params (nth t 2) (term-level-params (nth t 1) acc))
    (:lam :pi) (term-level-params (nth t 3) (term-level-params (nth t 2) acc))
    :let (term-level-params (nth t 4) (term-level-params (nth t 3) (term-level-params (nth t 2) acc)))
    acc))

(defn- well-formed!
  "refuse a term that is not this kernel's data (an unknown head, a wrong arity, a literal that is no natural)"
  [t]
  (when-not (and (vector? t) (keyword? (nth t 0 nil))) (fail :malformed-term (pr-str t)))
  (case (nth t 0)
    :bvar (when-not (and (= 2 (count t)) (integer? (nth t 1)) (>= (nth t 1) 0)) (fail :malformed-term (pr-str t)))
    :sort (do (when-not (= 2 (count t)) (fail :malformed-term (pr-str t))) (l-params (nth t 1) #{}))
    :const (do (when-not (and (= 3 (count t)) (string? (nth t 1)) (vector? (nth t 2))) (fail :malformed-term (pr-str t)))
               (run! (fn [l] (l-params l #{})) (nth t 2)))
    :nat (when-not (and (= 2 (count t)) (integer? (nth t 1)) (>= (nth t 1) 0)) (fail :malformed-term (pr-str t)))
    :app (do (when-not (= 3 (count t)) (fail :malformed-term (show t)))
             (well-formed! (nth t 1)) (well-formed! (nth t 2)))
    (:lam :pi) (do (when-not (or (= 4 (count t)) (= 5 (count t))) (fail :malformed-term (show t)))
                   (well-formed! (nth t 2)) (well-formed! (nth t 3)))
    :let (do (when-not (= 5 (count t)) (fail :malformed-term (show t)))
             (well-formed! (nth t 2)) (well-formed! (nth t 3)) (well-formed! (nth t 4)))
    (fail :malformed-term (pr-str (nth t 0))))
  nil)

;; ── the environment ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn empty-env
  "an environment with no declaration"
  []
  {:decls {} :order []})

(defn decl
  "the checked constant `name` of env (nil when there is none): a map with :kind :axiom :def :theorem :induct :ctor
   :rec, its :levels and :type, and the fields of its kind"
  [env name]
  (get (:decls env) name))

(defn decl-names
  "every constant of env, in the order they were added"
  [env]
  (:order env))

(defn- env-add [env info]
  (when (contains? (:decls env) (:name info)) (fail :already-declared (:name info)))
  {:decls (assoc (:decls env) (:name info) info) :order (conj (:order env) (:name info))})

;; ── the checker's state: one per check, never shared ─────────────────────────────────────────────────────────────────
;; :lps is the set of level parameters a declaration may name (nil: any). :lctx holds the locals made so far; their
;; ids come from :next, so an id is never reused within a check.

(defn- mk-tc [env lps] {:env env :lps lps :lctx (atom {}) :next (atom 0) :accel true})

(defn- with-env [tc env] (assoc tc :env env))
(defn- with-lps [tc lps] (assoc tc :lps lps))

(defn- fresh!
  "a new local of the given name, type and binder info"
  [tc nm ty bi]
  (let [id (swap! (:next tc) inc)]
    (swap! (:lctx tc) assoc id {:name nm :type ty :bi bi})
    [:fvar id]))

(defn- fresh-for!
  "a new local for the binder of the pi or lambda t, whose domain is already instantiated"
  [tc t]
  (fresh! tc (nth t 1) (nth t 2) (bi-of t)))

(defn- local [tc x]
  (let [d (get @(:lctx tc) (nth x 1))]
    (when (nil? d) (fail :unknown-local (pr-str x)))
    d))

(defn- get-decl [tc nm]
  (let [d (get (:decls (:env tc)) nm)]
    (when (nil? d) (fail :unknown-constant nm))
    d))

(defn- mk-binding
  "the pi or lambda (kind) over the locals xs, in order, of body"
  [tc kind xs body]
  (let [n (count xs)]
    (if (zero? n)
      body
      (let [pos (zipmap (map (fn [x] (nth x 1)) xs) (range))
            lctx @(:lctx tc)]
        (loop [i (dec n) acc (abstract* body pos n 0)]
          (if (neg? i)
            acc
            (let [d (get lctx (nth (nth xs i) 1))]
              (recur (dec i) [kind (:name d) (abstract* (:type d) pos i 0) acc (:bi d)]))))))))

;; ── the Nat literal extension, and the declarations it rests on ──────────────────────────────────────────────────────

(def ^:private c-nat [:const "Nat" []])
(def ^:private c-bool [:const "Bool" []])
(def ^:private c-zero [:const "Nat.zero" []])
(def ^:private c-succ [:const "Nat.succ" []])
(def ^:private c-true [:const "Bool.true" []])
(def ^:private c-false [:const "Bool.false" []])
(def ^:private type0 [:sort [:succ [:zero]]])

(defn- nrec
  "Nat.rec.{1} (fun _ => C) z s n, with C a closed type"
  [c z s n]
  (mk-app [:const "Nat.rec" [[:succ [:zero]]]] [[:lam "x" c-nat c :default] z s n]))

(defn- brec
  "Bool.rec.{1} (fun _ => C) f t b"
  [c f t b]
  (mk-app [:const "Bool.rec" [[:succ [:zero]]]] [[:lam "x" c-bool c :default] f t b]))

(def ^:private nat->nat [:pi "x" c-nat c-nat :default])
(def ^:private nat->bool [:pi "x" c-nat c-bool :default])
(def ^:private nat2 [:pi "n" c-nat [:pi "m" c-nat c-nat :default] :default])
(def ^:private nat2bool [:pi "n" c-nat [:pi "m" c-nat c-bool :default] :default])
(defn- napp [f & as] (mk-app [:const f []] as))
(defn- lam-nat [nm body] [:lam nm c-nat body :default])

(def reserved
  "THE DECLARATIONS THE NAT EXTENSION RESTS ON, each as this kernel requires it. A declaration under one of these names
   is accepted only when it is the one here; so a literal's native arithmetic is the arithmetic of the definition the
   environment holds, by construction. Nat and Bool are Lean's; each function is its definition by Nat.rec:
     Nat.pred n   = Nat.rec 0 (fun k _ => k) n
     Nat.add n m  = Nat.rec n (fun _ ih => succ ih) m
     Nat.sub n m  = Nat.rec n (fun _ ih => pred ih) m
     Nat.mul n m  = Nat.rec 0 (fun _ ih => add ih n) m
     Nat.beq n m  = Nat.rec (fun m => rec true (fun _ _ => false) m) (fun _ ih m => rec false (fun k _ => ih k) m) n m
     Nat.ble n m  = Nat.rec (fun _ => true) (fun _ ih m => rec false (fun k _ => ih k) m) n m
     Nat.div x y  = go x x, go 0 _ = 0, go (f+1) x = if 1 <= y and y <= x then succ (go f (x - y)) else 0
     Nat.mod x y  = go x x, go 0 x = x, go (f+1) x = if 1 <= y and y <= x then go f (x - y) else x
   (go's fuel is x: each step lowers x by y >= 1, so the fuel never runs out before x < y; x / 0 = 0 and x % 0 = x,
   as Lean's.)"
  {"Nat" {:kind :inductive :levels [] :params 0
          :types [{:name "Nat" :type type0
                   :ctors [{:name "Nat.zero" :type c-nat}
                           {:name "Nat.succ" :type [:pi "n" c-nat c-nat :default]}]}]}
   "Bool" {:kind :inductive :levels [] :params 0
           :types [{:name "Bool" :type type0
                    :ctors [{:name "Bool.false" :type c-bool}
                            {:name "Bool.true" :type c-bool}]}]}
   "Nat.pred" {:kind :def :levels [] :type nat->nat
               :value (lam-nat "n" (nrec c-nat c-zero (lam-nat "k" (lam-nat "ih" [:bvar 1])) [:bvar 0]))}
   "Nat.add" {:kind :def :levels [] :type nat2
              :value (lam-nat "n" (lam-nat "m" (nrec c-nat [:bvar 1]
                                                     (lam-nat "k" (lam-nat "ih" [:app c-succ [:bvar 0]]))
                                                     [:bvar 0])))}
   "Nat.sub" {:kind :def :levels [] :type nat2
              :value (lam-nat "n" (lam-nat "m" (nrec c-nat [:bvar 1]
                                                     (lam-nat "k" (lam-nat "ih" (napp "Nat.pred" [:bvar 0])))
                                                     [:bvar 0])))}
   "Nat.mul" {:kind :def :levels [] :type nat2
              :value (lam-nat "n" (lam-nat "m" (nrec c-nat c-zero
                                                     (lam-nat "k" (lam-nat "ih" (napp "Nat.add" [:bvar 0] [:bvar 3])))
                                                     [:bvar 0])))}
   "Nat.beq" {:kind :def :levels [] :type nat2bool
              :value (lam-nat "n" (lam-nat "m"
                       (mk-app (nrec nat->bool
                                     (lam-nat "m" (nrec c-bool c-true (lam-nat "k" [:lam "ih" c-bool c-false :default])
                                                        [:bvar 0]))
                                     (lam-nat "k" [:lam "ih" nat->bool
                                                   (lam-nat "m" (nrec c-bool c-false
                                                                      (lam-nat "j" [:lam "ih2" c-bool [:app [:bvar 3] [:bvar 1]]
                                                                                    :default])
                                                                      [:bvar 0]))
                                                   :default])
                                     [:bvar 1])
                               [[:bvar 0]])))}
   "Nat.ble" {:kind :def :levels [] :type nat2bool
              :value (lam-nat "n" (lam-nat "m"
                       (mk-app (nrec nat->bool
                                     (lam-nat "m" c-true)
                                     (lam-nat "k" [:lam "ih" nat->bool
                                                   (lam-nat "m" (nrec c-bool c-false
                                                                      (lam-nat "j" [:lam "ih2" c-bool [:app [:bvar 3] [:bvar 1]]
                                                                                    :default])
                                                                      [:bvar 0]))
                                                   :default])
                                     [:bvar 1])
                               [[:bvar 0]])))}
   ;; under: x y · f ih x'   — y is bvar 3, ih bvar 1, x' bvar 0
   "Nat.div" {:kind :def :levels [] :type nat2
              :value (lam-nat "x" (lam-nat "y"
                       (mk-app (nrec nat->nat
                                     (lam-nat "x" c-zero)
                                     (lam-nat "f" [:lam "ih" nat->nat
                                                   (lam-nat "x"
                                                     (brec c-nat c-zero
                                                           (brec c-nat c-zero
                                                                 [:app c-succ [:app [:bvar 1] (napp "Nat.sub" [:bvar 0] [:bvar 3])]]
                                                                 (napp "Nat.ble" [:bvar 3] [:bvar 0]))
                                                           (napp "Nat.ble" [:nat 1] [:bvar 3])))
                                                   :default])
                                     [:bvar 1])
                               [[:bvar 1]])))}
   "Nat.mod" {:kind :def :levels [] :type nat2
              :value (lam-nat "x" (lam-nat "y"
                       (mk-app (nrec nat->nat
                                     (lam-nat "x" [:bvar 0])
                                     (lam-nat "f" [:lam "ih" nat->nat
                                                   (lam-nat "x"
                                                     (brec c-nat [:bvar 0]
                                                           (brec c-nat [:bvar 0]
                                                                 [:app [:bvar 1] (napp "Nat.sub" [:bvar 0] [:bvar 3])]
                                                                 (napp "Nat.ble" [:bvar 3] [:bvar 0]))
                                                           (napp "Nat.ble" [:nat 1] [:bvar 3])))
                                                   :default])
                                     [:bvar 1])
                               [[:bvar 1]])))}})

(def ^:private reserved-names
  ;; every name a reserved declaration introduces
  (into #{"Nat.zero" "Nat.succ" "Nat.rec" "Bool.false" "Bool.true" "Bool.rec"} (keys reserved)))

(defn reserved-decl
  "the declaration this kernel requires under a reserved name (the prelude adds exactly these), nil for another name"
  [nm]
  (when-let [d (get reserved nm)] (assoc d :name nm)))

(defn- decl-shape=
  "is the offered declaration the reserved one: the same kind, levels and terms (up to binder names)"
  [a b]
  (and (= (:kind a) (:kind b))
       (= (vec (:levels a)) (vec (:levels b)))
       (if (= :inductive (:kind a))
         (and (= (:params a) (:params b))
              (= (count (:types a)) (count (:types b)))
              (every? true?
                      (map (fn [x y]
                             (and (= (:name x) (:name y)) (aeq? (:type x) (:type y))
                                  (= (count (:ctors x)) (count (:ctors y)))
                                  (every? true? (map (fn [c e] (and (= (:name c) (:name e)) (aeq? (:type c) (:type e))))
                                                     (:ctors x) (:ctors y)))))
                           (:types a) (:types b))))
         (and (aeq? (:type a) (:type b)) (aeq? (:value a) (:value b))))))

(defn- nat-bin
  "the native arithmetic of an accelerated binary function on two literals (nil: not accelerated)"
  [nm a b]
  (case nm
    "Nat.add" [:nat (+' a b)]
    "Nat.sub" [:nat (if (< a b) 0 (- a b))]
    "Nat.mul" [:nat (*' a b)]
    "Nat.div" [:nat (if (zero? b) 0 (quot a b))]
    "Nat.mod" [:nat (if (zero? b) a (mod a b))]
    "Nat.beq" (if (= a b) c-true c-false)
    "Nat.ble" (if (<= a b) c-true c-false)
    nil))

(defn- nat-bin? [nm]
  (case nm
    ("Nat.add" "Nat.sub" "Nat.mul" "Nat.div" "Nat.mod" "Nat.beq" "Nat.ble") true
    false))

(defn- nat-lit->ctor
  "a literal as Nat.zero or Nat.succ of the literal before it"
  [t]
  (let [n (nth t 1)] (if (zero? n) c-zero [:app c-succ [:nat (- n 1)]])))

;; ── reduction ────────────────────────────────────────────────────────────────────────────────────────────────────────

(declare whnf* infer* defeq)

(defn- beta
  "the lambda f applied to args: as many binders as there are arguments are opened at once"
  [f args]
  (let [n (count args)]
    (loop [b f k 0]
      (if (and (< k n) (= :lam (nth b 0)))
        (recur (nth b 3) (inc k))
        (mk-app (inst* b (subvec args 0 k) k 0) (subvec args k))))))

(defn- k-major
  "to_cnstr_when_K: under a recursor with K (a proposition with one constructor that has no fields), a major
   premise whose type is the constructor's own type is that constructor, whatever term it is (nil otherwise)"
  [tc info major]
  (let [ty (whnf* tc (infer* tc major false))
        tf (app-fn ty)]
    (when (and (= :const (nth tf 0)) (= (nth tf 1) (:induct info)))
      (let [targs (app-args ty)
            np (:params info)
            ind (get (:decls (:env tc)) (:induct info))]
        (when (>= (count targs) np)
          (let [c (mk-app [:const (nth (:ctors ind) 0) (nth tf 2)] (subvec targs 0 np))]
            (when (defeq tc ty (infer* tc c false)) c)))))))

(defn- reduce-rec
  "iota: the recursor constant f applied to args, when its major premise is a constructor application (nil otherwise)"
  [tc f args]
  (let [info (get (:decls (:env tc)) (nth f 1))]
    (when (and (some? info) (= :rec (:kind info)))
      (let [np (:params info)
            pre (+ np (:motives info) (:minors info))
            major-idx (+ pre (:indices info))]
        (when (and (< major-idx (count args)) (= (count (nth f 2)) (count (:levels info))))
          (let [m (nth args major-idx)
                m0 (whnf* tc (or (when (:k info) (k-major tc info m)) m))
                major (if (= :nat (nth m0 0)) (nat-lit->ctor m0) m0)
                mf (app-fn major)]
            (when (= :const (nth mf 0))
              (when-let [rule (some (fn [r] (when (= (:ctor r) (nth mf 1)) r)) (:rules info))]
                (let [margs (app-args major)
                      nf (:fields rule)]
                  (when (= (count margs) (+ np nf))
                    (let [rhs (inst-levels (:rhs rule) (zipmap (:levels info) (nth f 2)))]
                      (mk-app (beta rhs (into (subvec args 0 pre) (subvec margs np)))
                              (subvec args (inc major-idx))))))))))))))

(defn- whnf-core
  "weak head normal form without delta: beta, zeta, iota"
  [tc t]
  (case (nth t 0)
    (:sort :pi :lam :nat :const :fvar) t
    :let (whnf-core tc (inst1 (nth t 4) (nth t 3)))
    :app (let [f0 (app-fn t)
               args (app-args t)
               f (whnf-core tc f0)]
           (if (= :lam (nth f 0))
             (whnf-core tc (beta f args))
             (let [r (when (= :const (nth f 0)) (reduce-rec tc f args))]
               (cond (some? r) (whnf-core tc r)
                     (identical? f f0) t
                     :else (mk-app f args)))))
    :bvar (fail :loose-bvar (show t))
    (fail :malformed-term (pr-str (nth t 0)))))

(defn- nat-value
  "the natural a term is, once in weak head normal form (nil: not a literal)"
  [tc t]
  (let [w (whnf* tc t)]
    (cond (= :nat (nth w 0)) (nth w 1)
          (and (= :const (nth w 0)) (= "Nat.zero" (nth w 1))) 0
          :else nil)))

(defn- reduce-nat
  "the Nat literal extension: Nat.succ of a literal, an accelerated function of two literals (nil otherwise)"
  [tc t]
  (when (and (:accel tc) (= :app (nth t 0)))
    (let [f (nth t 1)]
      (cond (= :const (nth f 0))
            (when (= "Nat.succ" (nth f 1))
              (when-let [n (nat-value tc (nth t 2))] [:nat (+' n 1)]))

            (and (= :app (nth f 0)) (= :const (nth (nth f 1) 0)) (nat-bin? (nth (nth f 1) 1)))
            (when-let [a (nat-value tc (nth f 2))]
              (when-let [b (nat-value tc (nth t 2))]
                (nat-bin (nth (nth f 1) 1) a b)))

            :else nil))))

(defn- delta-info
  "the definition a term's head unfolds to (nil: none). Theorems never unfold."
  [tc t]
  (let [f (app-fn t)]
    (when (= :const (nth f 0))
      (let [d (get (:decls (:env tc)) (nth f 1))]
        (when (and (some? d) (= :def (:kind d)) (= (count (nth f 2)) (count (:levels d)))) d)))))

(defn- unfold
  "delta: t with its head definition d unfolded"
  [t d]
  (let [f (app-fn t)
        v (inst-levels (:value d) (zipmap (:levels d) (nth f 2)))]
    (if (= :app (nth t 0)) (beta v (app-args t)) v)))

(defn- whnf*
  "weak head normal form: whnf-core, the Nat extension, delta, until none applies"
  [tc t]
  (loop [t t]
    (let [t (whnf-core tc t)
          r (reduce-nat tc t)]
      (if (some? r)
        (recur r)
        (let [d (delta-info tc t)]
          (if (some? d) (recur (unfold t d)) t))))))

;; ── definitional equality (Lean's is_def_eq) ─────────────────────────────────────────────────────────────────────────

(defn- defeq-binding
  "two lambdas or two pis: the domains, then the bodies under one local"
  [tc t s]
  (let [k (nth t 0)]
    (loop [t t s s xs []]
      (if (and (= k (nth t 0)) (= k (nth s 0)))
        (let [dt (inst-rev (nth t 2) xs)
              ds (inst-rev (nth s 2) xs)]
          (if (or (aeq? dt ds) (defeq tc dt ds))
            (recur (nth t 3) (nth s 3) (conj xs (fresh! tc (nth s 1) ds (bi-of s))))
            false))
        (defeq tc (inst-rev t xs) (inst-rev s xs))))))

(defn- quick-defeq
  "true or false where the answer is immediate, nil where it is not"
  [tc t s]
  (if (identical? t s)
    true
    (let [kt (nth t 0) ks (nth s 0)]
      (cond (and (= kt :sort) (= ks :sort)) (level-equiv? (nth t 1) (nth s 1))
            (and (= kt :nat) (= ks :nat)) (= (nth t 1) (nth s 1))
            (and (= kt ks) (or (= kt :lam) (= kt :pi))) (defeq-binding tc t s)
            (aeq? t s) true
            :else nil))))

(defn- prop?
  "is the type ty a proposition: its own type is Sort 0"
  [tc ty]
  (let [s (whnf* tc (infer* tc ty false))]
    (and (= :sort (nth s 0)) (l-zero? (level-normalize (nth s 1))))))

(defn- proof-irrel
  "two proofs of one proposition are equal: true / false when t is a proof, nil when it is not"
  [tc t s]
  (let [tt (infer* tc t false)]
    (when (prop? tc tt)
      (defeq tc tt (infer* tc s false)))))

(defn- nat-pred
  "the predecessor of a successor: of a literal above 0, of Nat.succ x (nil otherwise)"
  [t]
  (cond (= :nat (nth t 0)) (when (pos? (nth t 1)) [:nat (- (nth t 1) 1)])
        (and (= :app (nth t 0)) (= :const (nth (nth t 1) 0)) (= "Nat.succ" (nth (nth t 1) 1))) (nth t 2)
        :else nil))

(defn- nat-lit-ext
  "the natural a literal or Nat.zero is, without reducing (nil otherwise)"
  [t]
  (cond (= :nat (nth t 0)) (nth t 1)
        (and (= :const (nth t 0)) (= "Nat.zero" (nth t 1))) 0
        :else nil))

(defn- defeq-offset-nat
  "is_def_eq_offset_nat: literals compare by value, successors by their predecessors (nil: neither)"
  [tc t s]
  (when (:accel tc)
    (let [a (nat-lit-ext t) b (nat-lit-ext s)]
      (if (and (some? a) (some? b))
        (= a b)
        (let [pt (nat-pred t) ps (nat-pred s)]
          (when (and (some? pt) (some? ps)) (defeq tc pt ps)))))))

(defn- defeq-args [tc t s]
  (let [as (app-args t) bs (app-args s)]
    (and (= (count as) (count bs))
         (loop [i 0] (cond (= i (count as)) true
                           (defeq tc (nth as i) (nth bs i)) (recur (inc i))
                           :else false)))))

(defn- defeq-eta
  "eta for functions: a lambda against a term of pi type"
  [tc t s]
  (when (and (= :lam (nth t 0)) (not= :lam (nth s 0)))
    (let [st (whnf* tc (infer* tc s false))]
      (when (= :pi (nth st 0))
        (defeq tc t [:lam (nth st 1) (nth st 2) [:app s [:bvar 0]] (bi-of st)])))))

(defn- defeq-rest
  "what is left once neither side unfolds: the same constant, the same local, applications argument by argument, eta"
  [tc t s]
  (let [kt (nth t 0) ks (nth s 0)]
    (cond (and (= kt :const) (= ks :const) (= (nth t 1) (nth s 1)) (levels-equiv? (nth t 2) (nth s 2))) true
          (and (= kt :fvar) (= ks :fvar) (= (nth t 1) (nth s 1))) true
          (and (= kt :app) (= ks :app) (defeq tc (app-fn t) (app-fn s)) (defeq-args tc t s)) true
          (true? (defeq-eta tc t s)) true
          (true? (defeq-eta tc s t)) true
          :else false)))

(defn- lazy-delta
  "lazy_delta_reduction: unfold the side of greater definitional height, compare, repeat"
  [tc t s]
  (loop [t t s s]
    (let [o (defeq-offset-nat tc t s)]
      (if (some? o)
        o
        (let [tv (reduce-nat tc t)]
          (if (some? tv)
            (defeq tc tv s)
            (let [sv (reduce-nat tc s)]
              (if (some? sv)
                (defeq tc t sv)
                (let [dt (delta-info tc t) ds (delta-info tc s)]
                  (if (and (nil? dt) (nil? ds))
                    (defeq-rest tc t s)
                    (let [same-head? (and (some? dt) (some? ds) (= (:height dt) (:height ds)))
                          args-eq? (and same-head? (= :app (nth t 0)) (= :app (nth s 0)) (= (:name dt) (:name ds))
                                        (levels-equiv? (nth (app-fn t) 2) (nth (app-fn s) 2))
                                        (defeq-args tc t s))]
                      (if args-eq?
                        true
                        (let [t-first? (or (nil? ds) (and (some? dt) (> (:height dt) (:height ds))))
                              s-first? (or (nil? dt) (and (some? ds) (> (:height ds) (:height dt))))
                              t2 (if (or t-first? same-head?) (whnf-core tc (unfold t dt)) t)
                              s2 (if (or s-first? same-head?) (whnf-core tc (unfold s ds)) s)
                              q (quick-defeq tc t2 s2)]
                          (if (some? q) q (recur t2 s2)))))))))))))))

(defn- defeq
  "is_def_eq_core"
  [tc t s]
  (let [q (quick-defeq tc t s)]
    (if (some? q)
      q
      (let [tn (whnf-core tc t)
            sn (whnf-core tc s)
            q (when-not (and (identical? tn t) (identical? sn s)) (quick-defeq tc tn sn))]
        (if (some? q)
          q
          (let [p (proof-irrel tc tn sn)]
            (if (some? p) p (lazy-delta tc tn sn))))))))

;; ── type inference (Lean's infer_type_core) ──────────────────────────────────────────────────────────────────────────

(defn- check-level! [tc l]
  (let [lps (:lps tc)]
    (when (some? lps)
      (doseq [p (l-params l #{})]
        (when-not (contains? lps p) (fail :undeclared-level p))))))

(defn- ensure-sort
  "the level of a term that is a sort, reducing it when it is not one yet"
  [tc s of]
  (if (= :sort (nth s 0))
    (nth s 1)
    (let [w (whnf* tc s)]
      (if (= :sort (nth w 0)) (nth w 1) (fail :not-a-type (show of))))))

(defn- ensure-pi [tc ty of]
  (if (= :pi (nth ty 0))
    ty
    (let [w (whnf* tc ty)]
      (if (= :pi (nth w 0)) w (fail :not-a-function (show of))))))

(defn- infer-app [tc t check?]
  (let [f (app-fn t)
        args (app-args t)
        n (count args)]
    (loop [i 0 j 0 fty (infer* tc f check?)]
      (if (= i n)
        (inst-rev fty (subvec args j i))
        (let [[fty j] (if (= :pi (nth fty 0))
                        [fty j]
                        [(ensure-pi tc (inst-rev fty (subvec args j i)) t) i])]
          (when check?
            (let [dom (inst-rev (nth fty 2) (subvec args j i))
                  aty (infer* tc (nth args i) true)]
              (when-not (defeq tc aty dom)
                (fail :type-mismatch "argument " (show (nth args i)) " has type " (show aty) ", expected " (show dom)
                      " in " (show t)))))
          (recur (inc i) j (nth fty 3)))))))

(defn- infer-lam [tc t check?]
  (loop [b t xs []]
    (if (= :lam (nth b 0))
      (let [d (inst-rev (nth b 2) xs)]
        (when check? (ensure-sort tc (infer* tc d true) d))
        (recur (nth b 3) (conj xs (fresh! tc (nth b 1) d (bi-of b)))))
      (mk-binding tc :pi xs (infer* tc (inst-rev b xs) check?)))))

(defn- infer-pi [tc t check?]
  (loop [b t xs [] us []]
    (if (= :pi (nth b 0))
      (let [d (inst-rev (nth b 2) xs)
            u (ensure-sort tc (infer* tc d check?) d)]
        (recur (nth b 3) (conj xs (fresh! tc (nth b 1) d (bi-of b))) (conj us u)))
      (let [body (inst-rev b xs)
            r (ensure-sort tc (infer* tc body check?) body)]
        [:sort (reduce (fn [acc u] (limax u acc)) r (rseq us))]))))

(defn- infer*
  "the type of t. check? true: every application's argument is checked against its domain, every binder's domain is
   a type, every level parameter is declared. check? false: the type of a term already known to be well typed."
  [tc t check?]
  (case (nth t 0)
    :fvar (:type (local tc t))
    :sort (do (when check? (check-level! tc (nth t 1))) [:sort [:succ (nth t 1)]])
    :const (let [d (get-decl tc (nth t 1))
                 ls (nth t 2)]
             (when-not (= (count ls) (count (:levels d)))
               (fail :level-count (nth t 1) " takes " (count (:levels d)) " universe levels, given " (count ls)))
             (when check? (run! (fn [l] (check-level! tc l)) ls))
             (inst-levels (:type d) (zipmap (:levels d) ls)))
    :nat (do (when-not (= :induct (:kind (get (:decls (:env tc)) "Nat"))) (fail :unknown-constant "Nat"))
             c-nat)
    :app (infer-app tc t check?)
    :lam (infer-lam tc t check?)
    :pi (infer-pi tc t check?)
    :let (let [ty (nth t 2) v (nth t 3)]
           (when check?
             (ensure-sort tc (infer* tc ty true) ty)
             (let [vt (infer* tc v true)]
               (when-not (defeq tc vt ty)
                 (fail :type-mismatch "let value " (show v) " has type " (show vt) ", expected " (show ty)))))
           (infer* tc (inst1 (nth t 4) v) check?))
    :bvar (fail :loose-bvar (show t))
    (fail :malformed-term (pr-str (nth t 0)))))

;; ── the interface over closed terms, and over a term in a context ────────────────────────────────────────────────────

(defn- open-ctx
  "the locals for a context [[name type] …] (each type names earlier entries by index, innermost 0): [tc xs pos]"
  [env ctx]
  (let [tc (mk-tc env nil)]
    (loop [i 0 xs []]
      (if (= i (count ctx))
        [tc xs (zipmap (map (fn [x] (nth x 1)) xs) (range))]
        (let [e (nth ctx i)]
          (recur (inc i) (conj xs (fresh! tc (nth e 0) (inst-rev (nth e 1) xs) :default))))))))

(defn infer
  "the type of term in env, every step checked; throws (ex-info, :vsm/reason in its data) when it has none. With a
   context, term and the answer name the context's entries by de Bruijn index."
  ([env term] (infer env [] term))
  ([env ctx term]
   (well-formed! term)
   (let [[tc xs pos] (open-ctx env ctx)
         n (count xs)]
     (abstract* (infer* tc (inst-rev term xs) true) pos n 0))))

(defn whnf
  "term in weak head normal form"
  ([env term] (whnf env [] term))
  ([env ctx term]
   (let [[tc xs pos] (open-ctx env ctx)
         n (count xs)]
     (abstract* (whnf* tc (inst-rev term xs)) pos n 0))))

(defn- norm*
  "t in normal form: weak head normal form at every level, under binders too"
  [tc t]
  (let [w (whnf* tc t)]
    (case (nth w 0)
      :app (mk-app (norm* tc (app-fn w)) (mapv (fn [a] (norm* tc a)) (app-args w)))
      (:lam :pi) (let [x (fresh! tc (nth w 1) (nth w 2) (bi-of w))
                       ty (norm* tc (nth w 2))
                       body (norm* tc (inst1 (nth w 3) x))]
                   [(nth w 0) (nth w 1) ty (abstract* body {(nth x 1) 0} 1 0) (bi-of w)])
      w)))

(defn norm
  "term in normal form: weak head normal form at every level, under binders too. NO CHECK USES IT. It serves the
   tactics (vs.vsm.tactic), and what a tactic builds with it comes back through add-decl like any other term."
  ([env term] (norm env [] term))
  ([env ctx term]
   (let [[tc xs pos] (open-ctx env ctx)
         n (count xs)]
     (abstract* (norm* tc (inst-rev term xs)) pos n 0))))

(defn whnf-no-delta
  "term in weak head normal form by beta, zeta and iota alone: no definition is unfolded"
  ([env term] (whnf-no-delta env [] term))
  ([env ctx term]
   (let [[tc xs pos] (open-ctx env ctx)
         n (count xs)]
     (abstract* (whnf-core tc (inst-rev term xs)) pos n 0))))

(defn unfold1
  "term with its head definition unfolded once and beta-reduced (nil when its head is no definition)"
  [env term]
  (let [tc (mk-tc env nil)
        d (delta-info tc term)]
    (when (some? d) (unfold term d))))

(defn defeq?
  "are a and b definitionally equal in env (both well typed)"
  ([env a b] (defeq? env [] a b))
  ([env ctx a b]
   (let [[tc xs _] (open-ctx env ctx)]
     (boolean (defeq tc (inst-rev a xs) (inst-rev b xs))))))

;; ── declarations ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- closed! [nm t]
  (well-formed! t)
  (when (loose? t) (fail :loose-bvar nm " holds a loose bound variable"))
  (when (has-fvar? t) (fail :free-variable nm " holds a free variable")))

(defn- levels! [lps]
  (when-not (and (every? string? lps) (= (count lps) (count (set lps))))
    (fail :duplicate-level "universe parameters " (pr-str lps))))

(defn- reserved! [d]
  (let [nm (:name d)]
    (when (and (contains? reserved-names nm) (not= :inductive (:kind d)))
      (let [r (reserved-decl nm)]
        (when-not (and (some? r) (decl-shape= d r))
          (fail :reserved-name nm " is one of the Nat extension's names and must be the kernel's own declaration"))))))

(defn- height-of
  "a definition's height: one more than the greatest height of a definition its value names (Lean's hint)"
  [env v]
  (inc (reduce (fn [h c] (let [d (get (:decls env) c)] (if (= :def (:kind d)) (max h (:height d)) h)))
               0
               (consts-of v #{}))))

(defn- add-axiom [env d]
  (let [lps (vec (:levels d))
        tc (mk-tc env (set lps))]
    (levels! lps)
    (closed! (:name d) (:type d))
    (ensure-sort tc (infer* tc (:type d) true) (:type d))
    (env-add env {:kind :axiom :name (:name d) :levels lps :type (:type d)})))

(defn- add-def [env d]
  (let [lps (vec (:levels d))
        tc (mk-tc env (set lps))
        ty (:type d)
        v (:value d)]
    (levels! lps)
    (closed! (:name d) ty)
    (closed! (:name d) v)
    (let [s (ensure-sort tc (infer* tc ty true) ty)]
      (when (and (= :theorem (:kind d)) (not (l-zero? s)))
        (fail :not-a-proposition (:name d) ": a theorem's statement is a proposition, and " (show ty) " is not")))
    (let [vt (infer* tc v true)]
      (when-not (defeq tc vt ty)
        (fail :type-mismatch (:name d) ": the value has type " (show vt) ", declared " (show ty))))
    (env-add env (if (= :theorem (:kind d))
                   {:kind :theorem :name (:name d) :levels lps :type ty :value v}
                   {:kind :def :name (:name d) :levels lps :type ty :value v :height (height-of env v)}))))

;; ── inductive declarations (Lean's add_inductive_fn, inductive.cpp) ──────────────────────────────────────────────────

(defn- ind-occ?
  "does a type being declared (names) occur in t"
  [names t]
  (case (nth t 0)
    :const (contains? names (nth t 1))
    :app (or (ind-occ? names (nth t 1)) (ind-occ? names (nth t 2)))
    (:lam :pi) (or (ind-occ? names (nth t 2)) (ind-occ? names (nth t 3)))
    :let (or (ind-occ? names (nth t 2)) (ind-occ? names (nth t 3)) (ind-occ? names (nth t 4)))
    false))

(defn- uniform-occs!
  "check_uniform_ind_occs: every occurrence of a type being declared, in a constructor's type, is applied to the
   declaration's universe levels and to its parameters"
  [names levels np cname t offset]
  (let [f (app-fn t)
        ind? (and (= :const (nth f 0)) (contains? names (nth f 1)))
        args (when ind? (app-args t))]
    (if (and ind? (<= (count args) np))
      (when-not (and (= (count args) np) (>= offset np) (= (nth f 2) levels)
                     (every? (fn [i] (= (nth args i) [:bvar (- (- offset 1) i)])) (range np)))
        (fail :invalid-occurrence cname ": " (nth f 1)
              " must be applied to the parameters and universe levels of the declaration"))
      (case (nth t 0)
        :app (do (uniform-occs! names levels np cname (nth t 1) offset)
                 (uniform-occs! names levels np cname (nth t 2) offset))
        (:lam :pi) (do (uniform-occs! names levels np cname (nth t 2) offset)
                       (uniform-occs! names levels np cname (nth t 3) (inc offset)))
        :let (do (uniform-occs! names levels np cname (nth t 2) offset)
                 (uniform-occs! names levels np cname (nth t 3) offset)
                 (uniform-occs! names levels np cname (nth t 4) (inc offset)))
        nil))))

(defn- nested-occs!
  "Lean eliminates nested occurrences (elim_nested_inductive) BEFORE it checks a declaration; this kernel has no such
   translation, so a type being declared that occurs in the arguments of an existing inductive type is refused here,
   in the same place: before the declaration is type-checked."
  [env names cname t]
  (case (nth t 0)
    :app (let [f (app-fn t)
               d (when (= :const (nth f 0)) (get (:decls env) (nth f 1)))]
           (when (and (some? d) (= :induct (:kind d)) (some (fn [a] (ind-occ? names a)) (app-args t)))
             (fail :nested-inductive cname " nests the types being declared inside " (nth f 1)
                   ": write a mutual block instead"))
           (nested-occs! env names cname (nth t 1))
           (nested-occs! env names cname (nth t 2)))
    (:lam :pi) (do (nested-occs! env names cname (nth t 2)) (nested-occs! env names cname (nth t 3)))
    :let (do (nested-occs! env names cname (nth t 2)) (nested-occs! env names cname (nth t 3))
             (nested-occs! env names cname (nth t 4)))
    nil))

(defn- valid-ind-app?
  "is_valid_ind_app(t, i): type i applied to the declaration's parameters, with no occurrence in its indices"
  [st t i]
  (let [f (app-fn t)
        args (app-args t)
        np (:np st)]
    (and (= f (nth (:consts st) i))
         (= (count args) (+ np (nth (:nidx st) i)))
         (every? (fn [j] (= (nth (:params st) j) (nth args j))) (range np))
         (not-any? (fn [a] (ind-occ? (:names st) a)) (subvec args np)))))

(defn- valid-ind-app-idx
  "the index of the type t is a valid application of, or -1"
  [st t]
  (loop [i 0] (cond (= i (count (:consts st))) -1
                    (valid-ind-app? st t i) i
                    :else (recur (inc i)))))

(defn- positivity!
  "check_positivity of one constructor field's type"
  [tc st t cname]
  (let [t (whnf* tc t)]
    (when (ind-occ? (:names st) t)
      (if (= :pi (nth t 0))
        (do (when (ind-occ? (:names st) (nth t 2))
              (fail :not-positive cname " has a non-positive occurrence of the types being declared"))
            (positivity! tc st (inst1 (nth t 3) (fresh-for! tc t)) cname))
        (when (neg? (valid-ind-app-idx st t))
          (let [f (app-fn t)
                d (when (= :const (nth f 0)) (get (:decls (:env tc)) (nth f 1)))]
            (if (and (some? d) (= :induct (:kind d)) (not (contains? (:names st) (nth f 1))))
              (fail :nested-inductive cname " nests the types being declared inside " (nth f 1)
                    ": write a mutual block instead")
              (fail :invalid-occurrence cname " holds a non-valid occurrence of the types being declared"))))))))

(defn- ind-types!
  "check_inductive_types: [params nidx result-level]"
  [tc types np]
  (loop [idx 0 params nil nidx [] rl nil]
    (if (= idx (count types))
      [params nidx rl]
      (let [ty (:type (nth types idx))
            _ (infer* tc ty true)
            first? (nil? params)
            [ps n lvl]
            (loop [t (whnf* tc ty) i 0 ps (if first? [] params) n 0]
              (if (= :pi (nth t 0))
                (cond (and (< i np) first?)
                      (let [x (fresh-for! tc t)] (recur (whnf* tc (inst1 (nth t 3) x)) (inc i) (conj ps x) n))

                      (< i np)
                      (do (when-not (defeq tc (nth t 2) (:type (local tc (nth ps i))))
                            (fail :param-mismatch "parameters of all inductive datatypes must match"))
                          (recur (whnf* tc (inst1 (nth t 3) (nth ps i))) (inc i) ps n))

                      :else
                      (let [x (fresh-for! tc t)] (recur (whnf* tc (inst1 (nth t 3) x)) (inc i) ps (inc n))))
                (do (when (< i np) (fail :param-count "number of parameters mismatch in inductive datatype declaration"))
                    (when-not (= :sort (nth t 0)) (fail :not-a-type (show ty)))
                    [ps n (nth t 1)])))]
        (when (and (some? rl) (not (level-equiv? lvl rl)))
          (fail :universe "mutually inductive types must live in the same universe"))
        (recur (inc idx) ps (conj nidx n) (if (some? rl) rl lvl))))))

(defn- ind-ctors!
  "check_constructors"
  [tc st types]
  (doseq [idx (range (count types))
          c (:ctors (nth types idx))]
    (let [cname (:name c)]
      (infer* tc (:type c) true)
      (loop [t (:type c) i 0]
        (if (= :pi (nth t 0))
          (if (< i (:np st))
            (do (when-not (defeq tc (nth t 2) (:type (local tc (nth (:params st) i))))
                  (fail :param-mismatch "arg #" (inc i) " of " cname " does not match the inductive datatype's parameters"))
                (recur (inst1 (nth t 3) (nth (:params st) i)) (inc i)))
            (let [s (ensure-sort tc (infer* tc (nth t 2) true) (nth t 2))]
              (when-not (or (level-geq? (:rl st) s) (l-zero? (:rl st)))
                (fail :universe "the universe of arg #" (inc i) " of " cname " is too big for the inductive datatype"))
              (positivity! tc st (nth t 2) cname)
              (recur (inst1 (nth t 3) (fresh-for! tc t)) (inc i))))
          (when-not (valid-ind-app? st t idx) (fail :bad-constructor "invalid return type for " cname)))))))

(defn- elim-only-zero?
  "elim_only_at_universe_zero: the recursor eliminates into Prop alone"
  [tc st types]
  (cond (l-never-zero? (:rl st)) false
        (> (count types) 1) true
        :else
        (let [cs (:ctors (nth types 0))]
          (cond (> (count cs) 1) true
                (empty? cs) false
                :else
                ;; one constructor: every field that is not a proof must occur in the result
                (loop [t (:type (nth cs 0)) i 0 to-check []]
                  (if (= :pi (nth t 0))
                    (let [x (fresh-for! tc t)
                          tc? (and (>= i (:np st))
                                   (not (l-zero? (ensure-sort tc (infer* tc (nth t 2) false) (nth t 2)))))]
                      (recur (inst1 (nth t 3) x) (inc i) (if tc? (conj to-check x) to-check)))
                    (let [rargs (app-args t)]
                      (boolean (some (fn [x] (not-any? (fn [r] (= r x)) rargs)) to-check)))))))))

(defn- ctor-fields
  "a constructor's fields over the parameters: [fields recursive-fields result-type], each field a fresh local"
  [tc st c rec?]
  (loop [t (:type c) i 0 bu [] u []]
    (if (= :pi (nth t 0))
      (if (< i (:np st))
        (recur (inst1 (nth t 3) (nth (:params st) i)) (inc i) bu u)
        (let [x (fresh-for! tc t)
              r? (and rec?
                      (>= (loop [ft (whnf* tc (nth t 2))]
                            (if (= :pi (nth ft 0))
                              (recur (whnf* tc (inst1 (nth ft 3) (fresh-for! tc ft))))
                              (valid-ind-app-idx st ft)))
                          0))]
          (recur (inst1 (nth t 3) x) (inc i) (conj bu x) (if r? (conj u x) u))))
      [bu u t])))

(defn- ind-indices
  "get_I_indices: [type-index indices] of a valid application"
  [st t]
  (let [r (valid-ind-app-idx st t)]
    (when (neg? r) (fail :bad-inductive "invalid inductive application in recursor construction: " (show t)))
    [r (subvec (app-args t) (:np st))]))

(defn- rec-arg-target
  "a recursive field u : xs -> I As is, opened: [xs type-index indices]"
  [tc st u]
  (loop [t (whnf* tc (infer* tc u false)) xs []]
    (if (= :pi (nth t 0))
      (let [x (fresh-for! tc t)] (recur (whnf* tc (inst1 (nth t 3) x)) (conj xs x)))
      (let [[i is] (ind-indices st t)] [xs i is]))))

(defn- short-name
  "a constructor's name less its type's prefix"
  [cname tname]
  (if (str/starts-with? cname (str tname ".")) (subs cname (inc (count tname))) cname))

(defn- explicit? [t] (= :default (bi-of t)))

(defn- loose-in-domain?
  "has_loose_bvars_in_domain(b, vidx, strict)"
  [b vidx]
  (loop [b b vidx vidx]
    (if (= :pi (nth b 0))
      (if (and (has-loose-bvar? (nth b 2) vidx)
               (or (explicit? b) (loose-in-domain? (nth b 3) 0)))
        true
        (recur (nth b 3) (inc vidx)))
      false)))

(defn- infer-implicit
  "infer_implicit(t, strict): a binder that a later explicit domain names becomes implicit"
  [t]
  (if (= :pi (nth t 0))
    (let [body (infer-implicit (nth t 3))]
      [:pi (nth t 1) (nth t 2) body (if (and (explicit? t) (loose-in-domain? body 0)) :implicit (bi-of t))])
    t))

(defn- add-inductive [env d]
  (let [lps (vec (:levels d))
        np (:params d)
        types (vec (map (fn [t] (assoc t :ctors (vec (:ctors t)))) (:types d)))
        nt (count types)
        tnames (mapv :name types)
        names (set tnames)
        levels (mapv (fn [u] [:param u]) lps)
        consts (mapv (fn [n] [:const n levels]) tnames)
        all-ctors (vec (mapcat :ctors types))]
    (levels! lps)
    (when (or (zero? nt) (not (integer? np)) (neg? np)) (fail :bad-inductive "no type, or no parameter count"))
    (when-not (= (count (set (concat tnames (map :name all-ctors)))) (+ nt (count all-ctors)))
      (fail :already-declared "a name is declared twice in the block"))
    (doseq [n (concat tnames (map :name all-ctors) (map (fn [n] (str n ".rec")) tnames))]
      (when (contains? (:decls env) n) (fail :already-declared n)))
    (doseq [t types]
      (closed! (:name t) (:type t))
      (doseq [c (:ctors t)]
        (closed! (:name c) (:type c))
        (nested-occs! env names (:name c) (:type c))
        (uniform-occs! names levels np (:name c) (:type c) 0)))
    (let [tc0 (mk-tc env (set lps))
          [params nidx rl] (ind-types! tc0 types np)
          st {:np np :names names :consts consts :params params :nidx nidx :rl rl}
          rec? (boolean (some (fn [c] (loop [t (:type c)]
                                        (and (= :pi (nth t 0))
                                             (or (ind-occ? names (nth t 2)) (recur (nth t 3))))))
                              all-ctors))
          reflexive? (boolean (some (fn [c] (loop [t (:type c)]
                                              (and (= :pi (nth t 0))
                                                   (or (and (= :pi (nth (nth t 2) 0)) (ind-occ? names (nth t 2)))
                                                       (recur (nth t 3))))))
                                    all-ctors))
          ;; declare_inductive_types
          env1 (reduce (fn [e idx]
                         (let [t (nth types idx)]
                           (env-add e {:kind :induct :name (:name t) :levels lps :type (:type t) :params np
                                       :indices (nth nidx idx) :all tnames :ctors (mapv :name (:ctors t))
                                       :rec? rec? :reflexive? reflexive?})))
                       env (range nt))
          tc1 (with-env tc0 env1)
          _ (ind-ctors! tc1 st types)
          ;; declare_constructors
          env2 (reduce (fn [e t]
                         (reduce (fn [e [cidx c]]
                                   (let [arity (loop [ty (:type c) k 0] (if (= :pi (nth ty 0)) (recur (nth ty 3) (inc k)) k))]
                                     (env-add e {:kind :ctor :name (:name c) :levels lps :type (:type c) :induct (:name t)
                                                 :cidx cidx :params np :fields (- arity np)})))
                                 e (map-indexed vector (:ctors t))))
                       env1 types)
          tc2 (with-env tc0 env2)
          ;; init_elim_level, init_K_target
          elim (if (elim-only-zero? tc2 st types)
                 lzero
                 [:param (loop [u "u" i 1] (if (some (fn [p] (= p u)) lps) (recur (str "u_" i) (inc i)) u))])
          k? (and (= nt 1) (l-zero? rl) (= 1 (count (:ctors (nth types 0))))
                  (let [ct (:type (nth (:ctors (nth types 0)) 0))]
                    (= np (loop [ty ct k 0] (if (= :pi (nth ty 0)) (recur (nth ty 3) (inc k)) k)))))
          elim-param? (= :param (nth elim 0))
          rec-lps (if elim-param? (into [(nth elim 1)] lps) lps)
          rec-levels (if elim-param? (into [elim] levels) levels)
          tcr (with-lps tc2 (set rec-lps))
          ;; mk_rec_infos: per type its indices, major premise and motive
          infos (mapv (fn [idx]
                        (let [is (loop [t (whnf* tcr (:type (nth types idx))) i 0 is []]
                                   (if (= :pi (nth t 0))
                                     (if (< i np)
                                       (recur (whnf* tcr (inst1 (nth t 3) (nth params i))) (inc i) is)
                                       (let [x (fresh-for! tcr t)]
                                         (recur (whnf* tcr (inst1 (nth t 3) x)) (inc i) (conj is x))))
                                     is))
                              major (fresh! tcr "t" (mk-app (mk-app (nth consts idx) params) is) :default)
                              mty (mk-binding tcr :pi (conj is major) [:sort elim])
                              motive (fresh! tcr (if (> nt 1) (str "motive_" (inc idx)) "motive") mty :default)]
                          {:indices is :major major :motive motive}))
                      (range nt))
          motives (mapv :motive infos)
          ;; the minor premises, type by type, constructor by constructor
          minors-by-type
          (mapv (fn [idx]
                  (let [t (nth types idx)]
                    (mapv (fn [c]
                            (let [[bu u rt] (ctor-fields tcr st c true)
                                  [it-idx it-is] (ind-indices st rt)
                                  capp [:app (mk-app (nth motives it-idx) it-is)
                                        (mk-app (mk-app [:const (:name c) levels] params) bu)]
                                  v (mapv (fn [ui]
                                            (let [[xs ih-idx ih-is] (rec-arg-target tcr st ui)
                                                  ih [:app (mk-app (nth motives ih-idx) ih-is) (mk-app ui xs)]]
                                              (fresh! tcr (str (:name (local tcr ui)) "_ih") (mk-binding tcr :pi xs ih)
                                                      :default)))
                                          u)
                                  mty (mk-binding tcr :pi bu (mk-binding tcr :pi v capp))]
                              (fresh! tcr (short-name (:name c) (:name t)) mty :default)))
                          (:ctors t))))
                (range nt))
          minors (vec (apply concat minors-by-type))
          minor-base (reductions + 0 (map count minors-by-type))
          ;; declare_recursors
          recs
          (mapv (fn [idx]
                  (let [t (nth types idx)
                        info (nth infos idx)
                        capp [:app (mk-app (:motive info) (:indices info)) (:major info)]
                        rty (infer-implicit
                             (mk-binding tcr :pi params
                               (mk-binding tcr :pi motives
                                 (mk-binding tcr :pi minors
                                   (mk-binding tcr :pi (:indices info)
                                     (mk-binding tcr :pi [(:major info)] capp))))))
                        rules
                        (mapv (fn [k]
                                (let [c (nth (:ctors t) k)
                                      [bu u _] (ctor-fields tcr st c true)
                                      v (mapv (fn [ui]
                                                (let [[xs it-idx it-is] (rec-arg-target tcr st ui)
                                                      rapp [:app (mk-app (mk-app (mk-app (mk-app
                                                                   [:const (str (nth tnames it-idx) ".rec") rec-levels]
                                                                   params) motives) minors) it-is)
                                                            (mk-app ui xs)]]
                                                  (mk-binding tcr :lam xs rapp)))
                                              u)
                                      eapp (mk-app (mk-app (nth minors (+ (nth minor-base idx) k)) bu) v)
                                      rhs (mk-binding tcr :lam params
                                            (mk-binding tcr :lam motives
                                              (mk-binding tcr :lam minors
                                                (mk-binding tcr :lam bu eapp))))]
                                  {:ctor (:name c) :fields (count bu) :rhs rhs}))
                              (range (count (:ctors t))))]
                    {:kind :rec :name (str (:name t) ".rec") :induct (:name t) :levels rec-lps :type rty :all tnames :params np
                     :indices (nth nidx idx) :motives nt :minors (count minors) :rules rules :k k?}))
                (range nt))
          env3 (reduce env-add env2 recs)
          tc3 (with-env tcr env3)]
      ;; check_recursors: each recursor's type is well typed, and each rule preserves types
      (doseq [idx (range nt)]
        (let [r (nth recs idx)
              info (nth infos idx)]
          (infer* tc3 (:type r) true)
          (let [pre (mk-app (mk-app (mk-app [:const (:name r) rec-levels] params) motives) minors)]
            (doseq [c (:ctors (nth types idx))]
              (let [[bu _ rt] (ctor-fields tc3 st c false)
                    [_ it-is] (ind-indices st rt)
                    lhs [:app (mk-app pre it-is) (mk-app (mk-app [:const (:name c) levels] params) bu)]
                    expected (infer* tc3 lhs true)
                    reduct (whnf-core tc3 lhs)
                    actual (infer* tc3 reduct true)]
                (when (identical? reduct lhs)
                  (fail :bad-inductive "the recursor rule for " (:name c) " does not fire"))
                (when-not (defeq tc3 actual expected)
                  (fail :bad-inductive "the recursor rule for " (:name c) " is not type-preserving")))))))
      env3)))

(defn- add-decl* [env d]
  (when-not (string? (:name d "")) (fail :malformed-decl "a declaration's name is a string"))
  (case (:kind d)
    :axiom (do (reserved! d) (add-axiom env d))
    (:def :theorem) (do (reserved! d) (add-def env d))
    :inductive (do (doseq [t (:types d)]
                     (let [nms (cons (:name t) (map :name (:ctors t)))]
                       (when (some (fn [n] (contains? reserved-names n)) nms)
                         (let [r (reserved-decl (:name t))]
                           (when-not (and (some? r) (decl-shape= d r))
                             (fail :reserved-name (:name t)
                                   " is one of the Nat extension's names and must be the kernel's own declaration"))))))
                   (add-inductive env d))
    (fail :malformed-decl "unknown kind " (pr-str (:kind d)))))

(defn add-decl
  "env with decl added, when the kernel accepts it: {:env env'}; else {:error {:reason <keyword> :decl <name>
   :detail <string>}}. decl is {:kind :axiom :name :levels :type} · {:kind :def … :value} · {:kind :theorem … :value} ·
   {:kind :inductive :levels :params n :types [{:name :type :ctors [{:name :type}]}]}."
  [env d]
  (try
    {:env (add-decl* env d)}
    (catch :default e
      (let [r (:vsm/reason (ex-data e))]
        (if (some? r)
          {:error {:reason r
                   :decl (or (:name d) (:name (first (:types d))))
                   :detail (ex-message e)}}
          (throw e))))))

;; ── readers ──────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn axioms-of
  "the names of the axioms the constant `name` depends on, transitively (a set; empty: proved from nothing)"
  [env name]
  (loop [todo [name] seen #{} out #{}]
    (if (empty? todo)
      out
      (let [n (peek todo)
            todo (pop todo)]
        (if (contains? seen n)
          (recur todo seen out)
          (let [d (get (:decls env) n)]
            (when (nil? d) (fail :unknown-constant n))
            (let [deps (consts-of (:type d) #{})
                  deps (if (some? (:value d)) (consts-of (:value d) deps) deps)
                  deps (reduce (fn [acc r] (consts-of (:rhs r) acc)) deps (:rules d))
                  deps (into deps (:ctors d))]
              (recur (into todo deps) (conj seen n) (if (= :axiom (:kind d)) (conj out n) out)))))))))

(defn ctors
  "an inductive type's constructor names, in declaration order"
  [env name]
  (:ctors (get (:decls env) name)))

(defn mutual-group
  "the names of the types declared in one block with `name`"
  [env name]
  (:all (get (:decls env) name)))

(defn fields
  "a structure's field names: the binder names of its one constructor, after the parameters"
  [env name]
  (let [d (get (:decls env) name)
        c (when (= 1 (count (:ctors d))) (get (:decls env) (nth (:ctors d) 0)))]
    (when (some? c)
      (loop [t (:type c) i 0 acc []]
        (if (= :pi (nth t 0))
          (recur (nth t 3) (inc i) (if (>= i (:params c)) (conj acc (nth t 1)) acc))
          acc)))))

(defn nat-extension-agrees?
  "does the native arithmetic of each accelerated function equal its definition's own reduction (the recursor, with
   the acceleration off) on every pair of naturals below n: the check of `reserved` by computation"
  [env n]
  (let [fast (mk-tc env nil)
        slow (assoc (mk-tc env nil) :accel false)
        norm (fn norm [tc t]
               ;; a closed Nat or Bool to a constructor tree, counted
               (let [w (whnf* tc t)]
                 (cond (= :nat (nth w 0)) (nth w 1)
                       (= :const (nth w 0)) (case (nth w 1) "Nat.zero" 0 "Bool.true" true "Bool.false" false (nth w 1))
                       (and (= :app (nth w 0)) (= c-succ (nth w 1))) (inc (norm tc (nth w 2)))
                       :else (show w))))
        unary (fn unary [k] (if (zero? k) c-zero [:app c-succ (unary (dec k))]))]
    (every? (fn [nm]
              (every? (fn [[a b]]
                        (= (norm fast (napp nm [:nat a] [:nat b]))
                           (norm slow (napp nm (unary a) (unary b)))))
                      (for [a (range n) b (range n)] [a b])))
            ["Nat.add" "Nat.sub" "Nat.mul" "Nat.div" "Nat.mod" "Nat.beq" "Nat.ble"])))
