(ns vs.vsm.surface
  "vs.vsm.surface — the surface of VsM's declarations and statements (docs/type-system/U6-vsm-model.md §2.1, §2.3):
   s-expressions in ansatz's shape → the terms of vs.vsm.kernel.

   It is OUTSIDE the trust base. Everything it produces goes through vs.vsm.kernel/add-decl, which checks every step,
   so a wrong guess here is a refusal there and never a wrong theorem (the de Bruijn criterion, §2.2).

   Terms
     x  VsM.V.vnil                 a local, else a constant (its implicit arguments and universe levels inferred)
     Prop  Type  (Type u) (Sort u)
     5  \"abc\"  [a b c]             a Nat (an Int where one is expected), a List Nat of UTF-16 units, a List
     (f a b)   (explicit f a b)    application; explicit gives every argument, the implicit ones too
     (forall [x T, y U] B)  (=> A B C)  (exists [x T] P)
     (fun [x T, y _] b)            _ takes the binder's type from the type expected
     (let [x v, y w] b)            a beta redex, so the value is checked once
     (if c a b)  (cond c a … :else z)   over Bool
     (match x (p b) …)             p: (ctor f g) · ctor · _ ; one level; the type expected of the match is its motive
     (the T e)
     (rec sub a …)                 inside defrec: the function on the recursive field sub of the arm
   A binder vector is name type pairs (or name :- type); `:implicit` before a pair makes it implicit.

   Declarations (run-decls)
     (inductive Name {:levels [u]}? [params] :type T? (ctor [f T] … :to R?) …)
     (structure Name {:levels [u]}? [params] (field T) …)      a one-constructor inductive, Name.mk, and its projections
     (mutual (inductive …) (inductive …))
     (def name {:levels [u]}? [binders] T body)
     (defrec name {:levels [u]}? [fixed] (x T) [varying] R (p b) …)    structural on x, by T.rec
     (defrec-mutual {:levels [u]}? [fixed] (name (x T) [varying] R (p b) …) …)
     (axiom name {:levels [u]}? [binders] T)"
  (:require [clojure.string :as str]
            [vs.vsm.kernel :as k]))

;; ── refusals ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- brief [x] (let [s (pr-str x)] (if (> (count s) 200) (str (subs s 0 200) " …") s)))

(defn- err [form & parts]
  (throw (ex-info (str "vs.vsm.surface: " (apply str parts) " — in " (brief form)) {:vsm/elab true :form form})))

(defn- need-expected! [form]
  (throw (ex-info (str "vs.vsm.surface: cannot infer the implicit arguments of " (brief form)
                       " without the type expected of it")
                  {:vsm/elab true :vsm/needs-expected true :form form})))

;; ── holes: what one application leaves to be inferred ────────────────────────────────────────────────────────────────
;; A term hole is the constant ?m.<n>, a level hole the parameter ?l.<n>. The state holds each hole's type and value.
;; Every hole of an application is made and solved at that application's depth; a value met j binders deeper is raised.

(defn- mk-st [] (atom {:n 0 :tm {} :lv {} :pending []}))

(defn- new-level! [st] (let [n (:n (swap! st update :n inc))] [:param (str "?l." n)]))

(defn- new-hole! [st ty]
  (let [nm (str "?m." (:n (swap! st update :n inc)))]
    (swap! st assoc-in [:tm nm] {:type ty})
    [:const nm []]))

(defn- hole-name [t] (when (and (= :const (nth t 0)) (str/starts-with? (nth t 1) "?")) (nth t 1)))
(defn- lhole-name [l] (when (and (= :param (nth l 0)) (str/starts-with? (nth l 1) "?")) (nth l 1)))

(defn- lholes? [l]
  (case (nth l 0)
    :param (str/starts-with? (nth l 1) "?")
    :succ (lholes? (nth l 1))
    (:max :imax) (or (lholes? (nth l 1)) (lholes? (nth l 2)))
    false))

(defn- holes? [t]
  (case (nth t 0)
    :const (or (str/starts-with? (nth t 1) "?") (boolean (some lholes? (nth t 2))))
    :sort (lholes? (nth t 1))
    :app (or (holes? (nth t 1)) (holes? (nth t 2)))
    (:lam :pi) (or (holes? (nth t 2)) (holes? (nth t 3)))
    :let (or (holes? (nth t 2)) (holes? (nth t 3)) (holes? (nth t 4)))
    false))

(defn- lsubst [s l]
  (case (nth l 0)
    :param (let [v (get (:lv s) (nth l 1))] (if (some? v) (lsubst s v) l))
    :succ [:succ (lsubst s (nth l 1))]
    :max (k/lmax (lsubst s (nth l 1)) (lsubst s (nth l 2)))
    :imax (k/limax (lsubst s (nth l 1)) (lsubst s (nth l 2)))
    l))

(defn- tsubst
  "t with every solved hole replaced; j: how many binders t sits under, past the depth its holes were made at"
  [s t j]
  (case (nth t 0)
    :const (let [nm (nth t 1)]
             (if (str/starts-with? nm "?")
               (let [v (:val (get (:tm s) nm))] (if (some? v) (k/lift (tsubst s v 0) j) t))
               (let [ls (nth t 2)] (if (empty? ls) t [:const nm (mapv (fn [l] (lsubst s l)) ls)]))))
    :sort [:sort (lsubst s (nth t 1))]
    :app (let [f (nth t 1) a (nth t 2) f2 (tsubst s f j) a2 (tsubst s a j)]
           (if (and (identical? f f2) (identical? a a2)) t [:app f2 a2]))
    (:lam :pi) [(nth t 0) (nth t 1) (tsubst s (nth t 2) j) (tsubst s (nth t 3) (inc j)) (k/bi-of t)]
    :let [:let (nth t 1) (tsubst s (nth t 2) j) (tsubst s (nth t 3) j) (tsubst s (nth t 4) (inc j))]
    t))

(defn- occurs? [nm t]
  (case (nth t 0)
    :const (= nm (nth t 1))
    :app (or (occurs? nm (nth t 1)) (occurs? nm (nth t 2)))
    (:lam :pi) (or (occurs? nm (nth t 2)) (occurs? nm (nth t 3)))
    :let (or (occurs? nm (nth t 2)) (occurs? nm (nth t 3)) (occurs? nm (nth t 4)))
    false))

(defn- loccurs? [nm l]
  (case (nth l 0)
    :param (= nm (nth l 1))
    :succ (loccurs? nm (nth l 1))
    (:max :imax) (or (loccurs? nm (nth l 1)) (loccurs? nm (nth l 2)))
    false))

;; the kernel's reductions over terms that may hold holes: a hole is a constant the kernel does not know, so a step
;; that would need its type throws, and the term is then left as it is
(defn- safe-whnf [env ctx t] (try (k/whnf env ctx t) (catch :default _ t)))
(defn- safe-whnf-core [env ctx t] (try (k/whnf-no-delta env ctx t) (catch :default _ t)))
(defn- safe-defeq [env ctx a b] (try (k/defeq? env ctx a b) (catch :default _ false)))

(defn- unify-level [st a b]
  (let [s @st a (lsubst s a) b (lsubst s b)
        ha (lhole-name a) hb (lhole-name b)]
    (cond (= a b) true
          (and ha (not (loccurs? ha b))) (do (swap! st assoc-in [:lv ha] b) true)
          (and hb (not (loccurs? hb a))) (do (swap! st assoc-in [:lv hb] a) true)
          (and (= :succ (nth a 0)) (= :succ (nth b 0))) (unify-level st (nth a 1) (nth b 1))
          (and (not (lholes? a)) (not (lholes? b))) (k/level-equiv? a b)
          ;; a max that is zero has both sides zero
          (and (= :zero (nth b 0)) (= :max (nth a 0))) (and (unify-level st (nth a 1) b) (unify-level st (nth a 2) b))
          (and (= :zero (nth a 0)) (= :max (nth b 0))) (and (unify-level st (nth b 1) a) (unify-level st (nth b 2) a))
          ;; anything else waits for the holes its sides name (check-pending!)
          :else (do (swap! st update :pending conj [a b]) true))))

(declare unify)

(defn- assign!
  "hole nm := t, met j binders below the hole's depth; then the hole's own type against t's, which solves levels"
  [env st ctx nm t j]
  (cond (some (fn [i] (k/has-loose-bvar? t i)) (range j)) false
        (occurs? nm t) false
        :else
        (let [v (if (zero? j) t (k/lift t (- j)))
              ctx0 (subvec ctx 0 (- (count ctx) j))
              hty (:type (get (:tm @st) nm))]
          (swap! st assoc-in [:tm nm :val] v)
          (when (and (some? hty) (not (holes? v)))
            (let [vt (try (k/infer env ctx0 v) (catch :default _ nil))]
              (when (some? vt) (unify env st ctx0 hty vt 0))))
          true)))

(defn- unify-struct [env st ctx a b j]
  (let [ka (nth a 0) kb (nth b 0)
        ha (hole-name a) hb (hole-name b)]
    (cond
      ha (assign! env st ctx ha b j)
      hb (assign! env st ctx hb a j)
      (and (= :sort ka) (= :sort kb)) (unify-level st (nth a 1) (nth b 1))
      (and (= :const ka) (= :const kb))
      (and (= (nth a 1) (nth b 1)) (= (count (nth a 2)) (count (nth b 2)))
           (every? true? (map (fn [x y] (unify-level st x y)) (nth a 2) (nth b 2))))
      (and (or (= :pi ka) (= :lam ka)) (= ka kb))
      (and (unify env st ctx (nth a 2) (nth b 2) j)
           (unify env st (conj ctx [(nth a 1) (tsubst @st (nth a 2) j)]) (nth a 3) (nth b 3) (inc j)))
      (and (= :app ka) (= :app kb))
      (let [aa (k/app-args a) ab (k/app-args b)]
        (and (= (count aa) (count ab))
             (unify env st ctx (k/app-fn a) (k/app-fn b) j)
             (every? true? (map (fn [x y] (unify env st ctx x y j)) aa ab))))
      :else false)))

(defn- unify
  "make a and b equal by solving holes: structurally first; when that fails, after reducing both"
  [env st ctx a b j]
  (let [s @st
        a (tsubst s a j)
        b (tsubst s b j)]
    (or (k/aeq? a b)
        (unify-struct env st ctx a b j)
        (do (reset! st s)
            (let [a2 (safe-whnf-core env ctx a) b2 (safe-whnf-core env ctx b)]
              (cond (not (and (k/aeq? a a2) (k/aeq? b b2))) (unify env st ctx a2 b2 j)
                    (not (or (holes? a) (holes? b))) (safe-defeq env ctx a b)
                    :else (let [a3 (safe-whnf env ctx a) b3 (safe-whnf env ctx b)]
                            (if (and (k/aeq? a a3) (k/aeq? b b3))
                              false
                              (unify env st ctx a3 b3 j)))))))))

(defn- check-pending! [st form]
  (let [s @st]
    (doseq [[a b] (:pending s)]
      (let [a (lsubst s a) b (lsubst s b)]
        (when (or (lholes? a) (lholes? b)) (err form "cannot infer a universe level: " (pr-str a) " against " (pr-str b)))
        (when-not (k/level-equiv? a b) (err form "universe levels " (pr-str a) " and " (pr-str b) " differ"))))
    (swap! st assoc :pending [])))

;; ── scope ────────────────────────────────────────────────────────────────────────────────────────────────────────────
;; sc: {:env :st :ctx [[name type] …] :lps #{level names} :open [prefixes] :rec {field-name ctx-position}}

(defn- push [sc nm ty] (update sc :ctx conj [nm ty]))

(defn- index-of
  "where x is in the vector v, or -1"
  [v x]
  (loop [i 0] (cond (>= i (count v)) -1 (= (nth v i) x) i :else (recur (inc i)))))

(defn- local-at
  "the context entry at position p: [term type]"
  [ctx p]
  (let [n (count ctx)] [[:bvar (- (- n 1) p)] (k/lift (nth (nth ctx p) 1) (- n p))]))

(defn- lookup-local [ctx nm]
  (loop [p (dec (count ctx))]
    (cond (neg? p) nil
          (= (nth (nth ctx p) 0) nm) (local-at ctx p)
          :else (recur (dec p)))))

(defn- resolve-const [sc nm]
  (let [env (:env sc)]
    (if (some? (k/decl env nm))
      nm
      (some (fn [p] (let [q (str p "." nm)] (when (some? (k/decl env q)) q))) (:open sc)))))

(defn- parse-level [sc l form]
  (cond (integer? l) (loop [i l acc k/lzero] (if (pos? i) (recur (dec i) [:succ acc]) acc))
        (symbol? l) (if (contains? (:lps sc) (str l)) [:param (str l)] (err form "unknown universe level " l))
        (and (seq? l) (= 'succ (first l))) [:succ (parse-level sc (second l) form)]
        (and (seq? l) (= 'max (first l))) (k/lmax (parse-level sc (nth l 1) form) (parse-level sc (nth l 2) form))
        (and (seq? l) (= 'imax (first l))) (k/limax (parse-level sc (nth l 1) form) (parse-level sc (nth l 2) form))
        :else (err form "not a universe level: " (pr-str l))))

(defn- parse-binders
  "a binder vector → [[name type-form binder-info] …]"
  [bv form]
  (when-not (vector? bv) (err form "binders are a vector of name type pairs, not " (brief bv)))
  (loop [xs (seq bv) acc []]
    (cond (nil? xs) acc
          (= :implicit (first xs))
          (do (when (< (count xs) 3) (err form "a binder is a name and a type"))
              (recur (nnext (next xs)) (conj acc [(str (second xs)) (nth xs 2) :implicit])))
          (= :- (second xs))
          (do (when (< (count xs) 3) (err form "a binder is a name and a type"))
              (recur (nnext (next xs)) (conj acc [(str (first xs)) (nth xs 2) :default])))
          :else
          (do (when (< (count xs) 2) (err form "a binder is a name and a type"))
              (recur (nnext xs) (conj acc [(str (first xs)) (second xs) :default]))))))

(def ^:private c-bool [:const "Bool" []])
(def ^:private c-nat [:const "Nat" []])
(def ^:private c-int [:const "Int" []])
(def ^:private l1 [:succ [:zero]])
(def ^:private list-nat [:app [:const "List" [[:zero]]] c-nat])

(declare elab)

(defn- sort-level
  "the level of the sort T is (T: the type of a type)"
  [sc T form]
  (let [w (if (= :sort (nth T 0)) T (safe-whnf (:env sc) (:ctx sc) T))]
    (when-not (= :sort (nth w 0)) (err form "is not a type: it has type " (k/show T 8)))
    (nth w 1)))

(defn- elab-type*
  "[type level] of a form that must be a type"
  [sc x]
  (let [[t T] (elab sc x nil)] [t (sort-level sc T x)]))

(defn- type-level [sc T form] (sort-level sc (k/infer (:env sc) (:ctx sc) T) form))

(defn- elab-binders
  "[scope' [[name type info level] …]]: each binder elaborated in the scope of those before it"
  [sc bs]
  (loop [sc sc bs (seq bs) acc []]
    (if (nil? bs)
      [sc acc]
      (let [[nm tf bi] (first bs)
            [t l] (elab-type* sc tf)]
        (recur (push sc nm t) (next bs) (conj acc [nm t bi l]))))))

(defn- mk-pi [bs body] (reduce (fn [acc [nm t bi]] [:pi nm t acc bi]) body (rseq (vec bs))))
(defn- mk-lam [bs body] (reduce (fn [acc [nm t bi]] [:lam nm t acc bi]) body (rseq (vec bs))))

;; ── application ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- head-of
  "[term type] of an application's head; a constant takes a fresh hole for each of its universe parameters"
  [sc f]
  (cond
    (and (vector? f) (= :vsm/done (nth f 0 nil))) [(nth f 1) (nth f 2)]
    (symbol? f)
    (let [nm (str f)]
      (or (lookup-local (:ctx sc) nm)
          (let [c (resolve-const sc nm)]
            (when (nil? c) (err f "unknown name " nm))
            (let [d (k/decl (:env sc) c)
                  ls (mapv (fn [_] (new-level! (:st sc))) (:levels d))]
              [[:const c ls] (k/inst-levels (:type d) (zipmap (:levels d) ls))]))))
    :else (elab sc f nil)))

(defn- try-elab
  "[term type] of x with no type expected, or nil when it cannot be elaborated without one"
  [sc x]
  (try (elab sc x nil)
       (catch :default e
         (if (:vsm/needs-expected (ex-data e)) nil (throw e)))))

(defn- elab-app [sc form f args expected explicit?]
  (let [st (:st sc) env (:env sc) ctx (:ctx sc)
        [f0 fty0] (head-of sc f)
        sub (fn [t] (tsubst @st t 0))
        to-pi (fn [t] (let [t (sub t)] (if (= :pi (nth t 0)) t (safe-whnf env ctx t))))]
    (loop [ft f0 fty fty0 args (seq args) post []]
      (let [fty (to-pi fty)
            pi? (= :pi (nth fty 0))]
        (cond
          (and pi? (not explicit?) (not= :default (k/bi-of fty)))
          (let [h (new-hole! st (nth fty 2))]
            (recur [:app ft h] (k/instantiate (nth fty 3) h) args post))

          (and pi? args)
          (let [a (first args)
                dom (sub (nth fty 2))]
            (if (holes? dom)
              (let [r (try-elab sc a)]
                (if (some? r)
                  (do (when-not (unify env st ctx dom (nth r 1) 0)
                        (err form "the argument " (brief a) " has type " (k/show (sub (nth r 1)) 8) ", expected "
                             (k/show (sub dom) 8)))
                      (recur [:app ft (nth r 0)] (k/instantiate (nth fty 3) (nth r 0)) (next args) post))
                  (let [h (new-hole! st nil)]
                    (recur [:app ft h] (k/instantiate (nth fty 3) h) (next args) (conj post [h a (nth fty 2)])))))
              (let [[t _] (elab sc a dom)]
                (recur [:app ft t] (k/instantiate (nth fty 3) t) (next args) post))))

          args (err form "too many arguments: " (k/show (sub ft) 6) " has type " (k/show fty 8))

          :else
          (do (when (some? expected) (unify env st ctx fty expected 0))
              (doseq [[h a dom] post]
                (let [dom (sub dom)]
                  (when (holes? dom) (need-expected! form))
                  (let [[t _] (elab sc a dom)]
                    (swap! st assoc-in [:tm (hole-name h) :val] t))))
              (let [t (sub ft) T (sub fty)]
                (when (or (holes? t) (holes? T)) (need-expected! form))
                [t T])))))))

;; ── literals ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- head-const [sc T]
  (let [w (safe-whnf (:env sc) (:ctx sc) T) f (k/app-fn w)]
    (when (= :const (nth f 0)) (nth f 1))))

(defn int-term
  "the Int i as a kernel term"
  [i]
  ;; -(i + 1), never -i - 1: the least long has no negation
  (if (neg? i) [:app [:const "Int.negSucc" []] [:nat (- (+ i 1))]] [:app [:const "Int.ofNat" []] [:nat i]]))

(defn- elab-num [sc x expected]
  (if (and (some? expected) (= "Int" (head-const sc expected)))
    [(int-term x) c-int]
    (do (when (neg? x) (err x "a negative numeral where a Nat is expected"))
        [[:nat x] c-nat])))

(defn list-term
  "the List.{l} T of the terms xs"
  [l T xs]
  (reduce (fn [acc x] (k/mk-app [:const "List.cons" [l]] [T x acc]))
          [:app [:const "List.nil" [l]] T]
          (rseq (vec xs))))

(defn units
  "a string's UTF-16 code units"
  [s]
  (mapv (fn [c] (int c)) s))

(defn string-term
  "a string as VsM's List Nat of UTF-16 code units"
  [s]
  (list-term [:zero] c-nat (map (fn [u] [:nat u]) (units s))))

(defn- elab-list [sc x expected]
  (let [et (when (some? expected)
             (let [w (safe-whnf (:env sc) (:ctx sc) expected)]
               (when (and (= :app (nth w 0)) (= "List" (nth (k/app-fn w) 1 nil))) (nth w 2))))]
    (if (some? et)
      [(list-term (nth (nth (k/app-fn (safe-whnf (:env sc) (:ctx sc) expected)) 2) 0) et
                  (map (fn [e] (nth (elab sc e et) 0)) x))
       expected]
      (do (when (empty? x) (need-expected! x))
          (let [[t0 T0] (elab sc (first x) nil)
                l (type-level sc T0 x)
                l0 (case (nth l 0) :succ (nth l 1) (err x "a List's elements live in a Type"))]
            [(list-term l0 T0 (cons t0 (map (fn [e] (nth (elab sc e T0) 0)) (rest x))))
             [:app [:const "List" [l0]] T0]])))))

;; ── binding forms ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- elab-pi [sc x]
  (let [[_ bv body] x
        [sc2 bs] (elab-binders sc (parse-binders bv x))
        [bt bl] (elab-type* sc2 body)]
    [(mk-pi bs bt) [:sort (reduce (fn [acc b] (k/limax (nth b 3) acc)) bl (rseq bs))]]))

(defn- elab-arrow [sc x]
  (let [parts (rest x)
        [a la] (elab-type* sc (first parts))]
    (if (nil? (next parts))
      [a [:sort la]]
      ;; the arrow's binder has a name no form can write, so it shadows no variable of the statement
      (let [[b Tb] (elab-arrow (push sc "a@" a) (cons '=> (rest parts)))]
        [[:pi "a@" a b :default] [:sort (k/limax la (nth Tb 1))]]))))

(defn- elab-exists [sc x]
  (let [[_ bv body] x
        bs (parse-binders bv x)]
    (when-not (= 1 (count bs)) (err x "exists binds one name"))
    (let [[nm tf _] (first bs)
          [T l] (elab-type* sc tf)
          [p _] (elab (push sc nm T) body [:sort [:zero]])]
      [(k/mk-app [:const "Exists" [l]] [T [:lam nm T p :default]]) [:sort [:zero]]])))

(defn- elab-fun [sc x expected]
  (let [[_ bv body] x
        go (fn go [sc bs expected]
             (if (empty? bs)
               (elab sc body expected)
               (let [[nm tf bi] (first bs)
                     e (when (some? expected)
                         (let [w (safe-whnf (:env sc) (:ctx sc) expected)] (when (= :pi (nth w 0)) w)))
                     T (if (= '_ tf)
                         (if (some? e) (nth e 2) (need-expected! x))
                         (nth (elab-type* sc tf) 0))
                     [bt bT] (go (push sc nm T) (rest bs) (when (some? e) (nth e 3)))]
                 [[:lam nm T bt bi] [:pi nm T bT bi]])))]
    (go sc (parse-binders bv x) expected)))

(defn- elab-let [sc x expected]
  (let [[_ bv body] x]
    (if (empty? bv)
      (elab sc body expected)
      (let [nm (str (first bv))
            [vt vT] (elab sc (second bv) nil)
            [bt bT] (elab (push sc nm vT) (list 'let (vec (drop 2 bv)) body)
                          (when (some? expected) (k/lift expected 1)))]
        [[:app [:lam nm vT bt :default] vt] (k/instantiate bT vt)]))))

(defn- elab-if [sc x expected]
  (let [[_ c a b] x
        [ct _] (elab sc c c-bool)
        [at aT] (elab sc a expected)
        R (or expected aT)
        [bt _] (elab sc b R)
        l (type-level sc R x)]
    [(k/mk-app [:const "Bool.rec" [l]] [[:lam "_" c-bool (k/lift R 1) :default] bt at ct]) R]))

(defn- elab-cond [sc x expected]
  (let [cs (rest x)]
    (when-not (and (even? (count cs)) (>= (count cs) 2) (= :else (nth cs (- (count cs) 2))))
      (err x "cond is test value pairs ending in :else value"))
    (if (= :else (first cs))
      (elab sc (second cs) expected)
      (elab-if sc (list 'if (first cs) (second cs) (cons 'cond (drop 2 cs))) expected))))

;; ── recursors: match and defrec ──────────────────────────────────────────────────────────────────────────────────────

(defn- ind-of
  "the inductive type T is an application of: {:name :levels :params :decl}"
  [sc T form]
  (let [env (:env sc)
        w (safe-whnf env (:ctx sc) T)
        f (k/app-fn w)
        d (when (= :const (nth f 0)) (k/decl env (nth f 1)))
        args (k/app-args w)]
    (when-not (= :induct (:kind d)) (err form "not an inductive type: " (k/show T 8)))
    (when-not (= (count args) (:params d))
      (err form "a value of the indexed family " (:name d) " is taken apart by a tactic, not by match"))
    {:name (nth f 1) :levels (nth f 2) :params args :decl d}))

(defn- ctor-telescope
  "a constructor's type over the actual parameters: the binder chain of its fields"
  [env cname levels params]
  (let [c (k/decl env cname)]
    (reduce (fn [t p] (k/instantiate (nth t 3) p))
            (k/inst-levels (:type c) (zipmap (:levels c) levels))
            params)))

(defn- find-arm
  "the arm for constructor cname of type tname: [field-names body], or nil"
  [arms cname tname form]
  (let [short (if (str/starts-with? cname (str tname ".")) (subs cname (inc (count tname))) cname)
        ;; the reader gives the pattern `nil` as the value nil, not a symbol
        named (fn [p] (let [h (if (seq? p) (first p) p) h (if (nil? h) "nil" (str h))] (or (= h cname) (= h short))))
        arm (or (first (filter (fn [a] (named (first a))) arms))
                (first (filter (fn [a] (= '_ (first a))) arms)))]
    (when (some? arm)
      (when-not (= 2 (count arm)) (err form "an arm is a pattern and a body: " (brief arm)))
      [(let [p (first arm)] (if (seq? p) (mapv str (rest p)) (when-not (= '_ p) []))) (second arm)])))

(defn- ih-type
  "the hypothesis for a recursive field of type ft (a chain of Pis ending in a type of the block): the same chain
   ending in the motive's body M"
  [ft M]
  (if (= :pi (nth ft 0))
    [:pi (nth ft 1) (nth ft 2) (ih-type (nth ft 3) (k/lift M 1)) :default]
    M))

(defn- field-groups
  "for each field of the constructor cname, which type of the block `all` it is a value of (after its Pis), or nil.
   Read from the constructor's DECLARATION, where a parameter is a variable: a field whose type is a parameter is
   never recursive, whatever the parameter is here (the snd of a Prod Nat (Prod Nat V) is no recursive field)"
  [env all cname]
  (let [d (k/decl env cname)
        np (:params d)]
    (loop [t (:type d) i 0 acc []]
      (if (= :pi (nth t 0))
        (if (< i np)
          (recur (nth t 3) (inc i) acc)
          (recur (nth t 3) (inc i)
                 (conj acc (let [h (k/app-fn (loop [ft (nth t 2)] (if (= :pi (nth ft 0)) (recur (nth ft 3)) ft)))]
                             (when (= :const (nth h 0))
                               (let [j (index-of all (nth h 1))] (when (>= j 0) j)))))))
        acc))))

(defn- rec-prefix
  "T.rec over its parameters, motives and minor premises, for the type `info` names. targets: {type-name {:M the
   motive's body, a type in sc that does not name the value · :arms · :body (fn [scope fields] [term type]) to
   elaborate an arm's body}}; a type of the block with no target takes PUnit. l: the motives' universe level."
  [sc info targets l form]
  (let [env (:env sc)
        d (:decl info)
        all (:all d)
        levels (:levels info)
        params (:params info)
        rd (k/decl env (str (:name info) ".rec"))
        rlevels (if (= (count (:levels rd)) (inc (count levels))) (into [l] levels) levels)
        punit [:const "PUnit" [l]]
        M-of (fn [tn] (let [t (get targets tn)] (if (some? t) (:M t) punit)))
        motives (mapv (fn [tn]
                        [:lam "x" (k/mk-app [:const tn levels] params) (k/lift (M-of tn) 1) :default])
                      all)
        minors
        (vec
         (mapcat
          (fn [tn]
            (let [td (k/decl env tn)
                  target (get targets tn)]
              (map
               (fn [cname]
                 (let [groups (field-groups env all cname)
                       arm (when (some? target) (find-arm (:arms target) cname tn form))
                       _ (when (and (some? target) (nil? arm)) (err form "no arm for " cname))
                       names (when (some? arm) (nth arm 0))
                       ;; the fields, then one hypothesis per recursive field
                       [sc2 fields]
                       (loop [t (ctor-telescope env cname levels params) sc2 sc i 0 fields []]
                         (if (= :pi (nth t 0))
                           (let [nm (if (some? names)
                                      (do (when (>= i (count names))
                                            (err form cname " has more fields than the pattern names"))
                                          (nth names i))
                                      "_")]
                             (recur (nth t 3) (push sc2 nm (nth t 2)) (inc i)
                                    (conj fields {:name nm :type (nth t 2) :pos (count (:ctx sc2))
                                                  :group (nth groups i)})))
                           (do (when (and (some? names) (not= i (count names)))
                                 (err form cname " has " i " fields, the pattern names " (count names)))
                               [sc2 fields])))
                       nf (count fields)
                       recs (filterv (fn [f] (some? (:group f))) fields)
                       [sc3 ihs recmap]
                       (loop [rs (seq recs) sc3 sc2 ihs [] recmap (or (:rec sc) {})]
                         (if (nil? rs)
                           [sc3 ihs recmap]
                           (let [f (first rs)
                                 depth (- (count (:ctx sc3)) (count (:ctx sc)))
                                 ft (safe-whnf env (:ctx sc3) (k/lift (:type f) (- (count (:ctx sc3)) (:pos f))))
                                 ty (ih-type ft (k/lift (M-of (nth all (:group f))) depth))
                                 nm (str (:name f) "_ih")]
                             (recur (next rs) (push sc3 nm ty) (conj ihs [nm ty :default])
                                    (if (= "_" (:name f)) recmap (assoc recmap (:name f) (count (:ctx sc3))))))))
                       depth (- (count (:ctx sc3)) (count (:ctx sc)))
                       body (if (some? target)
                              (nth ((:body target) (assoc sc3 :rec recmap) (nth arm 1) depth) 0)
                              [:const "PUnit.unit" [l]])]
                   (mk-lam (concat (map (fn [f] [(:name f) (:type f) :default]) fields) ihs) body)))
               (:ctors td))))
          all))]
    (k/mk-app [:const (str (:name info) ".rec") rlevels] (concat params motives minors))))

(defn- elab-match [sc x expected]
  (let [[_ scrut & arms] x
        _ (when (nil? expected) (need-expected! x))
        [xt xT] (elab sc scrut nil)
        info (ind-of sc xT x)
        l (type-level sc expected x)
        pre (rec-prefix sc info
                        {(:name info) {:M expected :arms arms
                                       :body (fn [sc2 body depth] (elab sc2 body (k/lift expected depth)))}}
                        l x)]
    [[:app pre xt] expected]))

(defn- elab-rec [sc x expected]
  (let [[_ sub & args] x
        p (get (:rec sc) (str sub))]
    (when (nil? p) (err x sub " is not a recursive field of the arm this is in"))
    (let [[t T] (local-at (:ctx sc) p)]
      (elab-app sc x [:vsm/done t T] args expected true))))

;; ── the elaborator ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn- elab*
  [sc x expected]
  (cond
    (symbol? x) (case (str x)
                  "Prop" [[:sort [:zero]] [:sort l1]]
                  "Type" [[:sort l1] [:sort [:succ l1]]]
                  (elab-app sc x x nil expected false))
    (integer? x) (elab-num sc x expected)
    (string? x) [(string-term x) list-nat]
    (true? x) [[:const "Bool.true" []] c-bool]
    (false? x) [[:const "Bool.false" []] c-bool]
    (vector? x) (elab-list sc x expected)
    (seq? x)
    (let [h (first x)]
      (case (if (symbol? h) (str h) "")
        ("forall" "pi") (elab-pi sc x)
        "=>" (elab-arrow sc x)
        "exists" (elab-exists sc x)
        "fun" (elab-fun sc x expected)
        "let" (elab-let sc x expected)
        "if" (elab-if sc x expected)
        "cond" (elab-cond sc x expected)
        "match" (elab-match sc x expected)
        "rec" (elab-rec sc x expected)
        "the" (let [[T _] (elab-type* sc (nth x 1))] (elab sc (nth x 2) T))
        "Type" (let [l (parse-level sc (nth x 1) x)] [[:sort [:succ l]] [:sort [:succ [:succ l]]]])
        "Sort" (let [l (parse-level sc (nth x 1) x)] [[:sort l] [:sort [:succ l]]])
        "explicit" (elab-app sc x (nth x 1) (drop 2 x) expected true)
        (elab-app sc x h (rest x) expected false)))
    :else (err x "not a term")))

(defn- elab
  "[term type] of the form x in scope sc; with a type expected, the term has it"
  [sc x expected]
  (let [[t T] (elab* sc x expected)]
    (when (and (some? expected) (not (k/aeq? T expected)) (not (safe-defeq (:env sc) (:ctx sc) T expected)))
      (err x "has type " (k/show T 8) ", expected " (k/show expected 8)))
    [t T]))

;; ── the interface over terms ─────────────────────────────────────────────────────────────────────────────────────────

(defn- top-scope [env opts]
  {:env env :st (mk-st) :ctx (vec (:ctx opts)) :lps (set (map str (:levels opts))) :open (vec (:open opts)) :rec nil})

(defn- finish [sc form r]
  (check-pending! (:st sc) form)
  r)

(defn elab-term
  "[term type] of a surface form in env. opts: {:ctx [[name type] …] :expected type :levels [names] :open [prefixes]}"
  ([env x] (elab-term env x {}))
  ([env x opts]
   (let [sc (top-scope env opts)]
     (finish sc x (elab sc x (:expected opts))))))

(defn elab-type
  "the kernel term of a surface form that is a type (a statement) in env"
  ([env x] (elab-type env x {}))
  ([env x opts]
   (let [sc (top-scope env opts)
         [t _] (finish sc x (elab-type* sc x))]
     t)))

;; ── declarations ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- add! [env d form]
  (let [r (k/add-decl env d)]
    (when (some? (:error r))
      (throw (ex-info (str "vs.vsm.surface: the kernel refused " (:decl (:error r)) " (" (name (:reason (:error r)))
                           "): " (:detail (:error r)))
                      {:vsm/elab true :vsm/kernel (:error r) :form form})))
    (:env r)))

(defn- split-opts
  "[opts rest] of a declaration's words after its name: an optional map first"
  [xs]
  (if (map? (first xs)) [(first xs) (rest xs)] [{} xs]))

(defn- qualify [tname cname] (let [c (str cname)] (if (str/includes? c ".") c (str tname "." c))))

(defn- inductive-spec
  "(inductive Name opts? [params] :type T? ctors…) → {:name :opts :params :type-form :ctors}"
  [x]
  (let [[_ nm & more] x
        [opts more] (split-opts more)
        [pv & more] more
        [tf more] (if (= :type (first more)) [(second more) (drop 2 more)] ['Type more])]
    {:name (str nm) :opts opts :params pv :type-form tf :ctors more :form x}))

(defn- declare-inductives
  "one block of inductive types (one, or the types of a mutual): elaborated against themselves as axioms, then handed
   to the kernel as one declaration"
  [env specs opts0]
  (let [s0 (first specs)
        opts (merge opts0 (:opts s0))
        lps (mapv str (:levels opts))
        levels (mapv (fn [u] [:param u]) lps)
        sc0 (top-scope env opts)
        pbs (parse-binders (:params s0) (:form s0))
        [scp ps] (elab-binders sc0 pbs)
        np (count ps)
        types (mapv (fn [s]
                      (let [[rt _] (elab-type* scp (:type-form s))]
                        (check-pending! (:st scp) (:form s))
                        {:name (:name s) :type (mk-pi ps rt) :spec s}))
                    specs)
        ;; the types stand as axioms while their constructors are elaborated
        env-ax (reduce (fn [e t] (add! e {:kind :axiom :name (:name t) :levels lps :type (:type t)} (:form (:spec t))))
                       env types)
        scp2 (assoc scp :env env-ax)
        implicit-ps (mapv (fn [[nm t _ l]] [nm t :implicit l]) ps)
        pvars (mapv (fn [i] [:bvar (- (- np 1) i)]) (range np))
        decl-types
        (mapv
         (fn [t]
           (let [s (:spec t)]
             {:name (:name t)
              :type (:type t)
              :ctors
              (mapv
               (fn [c]
                 (let [c (if (seq? c) c (list c))
                       cname (qualify (:name t) (first c))
                       parts (rest c)
                       [fparts to] (let [i (index-of (vec parts) :to)]
                                     (if (neg? i) [parts nil] [(take i parts) (nth (vec parts) (inc i))]))
                       fbs (vec (mapcat (fn [bv] (parse-binders bv c)) fparts))
                       [scf fs] (elab-binders scp2 fbs)
                       result (if (some? to)
                                (nth (elab-type* scf to) 0)
                                (k/mk-app [:const (:name t) levels]
                                          (map (fn [p] (k/lift p (count fs))) pvars)))]
                   (check-pending! (:st scf) c)
                   {:name cname :type (mk-pi (concat implicit-ps fs) result)}))
               (:ctors s))}))
         types)]
    (add! env {:kind :inductive :levels lps :params np :types decl-types} (:form s0))))

(defn- declare-structure
  "(structure Name opts? [params] (field T) …): the inductive Name with the one constructor Name.mk, and a projection
   Name.field for each field. A field's type names the parameters only."
  [env x opts0]
  (let [[_ nm & more] x
        [opts more] (split-opts more)
        [pv & fields] more
        tname (str nm)
        env1 (declare-inductives env
                                 [{:name tname :opts opts :params pv :type-form (or (:type opts) 'Type)
                                   :ctors [(cons 'mk (map (fn [[f T]] [f T]) fields))] :form x}]
                                 opts0)
        d (k/decl env1 tname)
        lps (:levels d)
        levels (mapv (fn [u] [:param u]) lps)
        np (:params d)
        ctor (k/decl env1 (str tname ".mk"))
        ;; the constructor's type is Π {params} (fields), Name params: read the binders back
        [pbs fbs] (loop [t (:type ctor) i 0 pbs [] fbs []]
                    (if (= :pi (nth t 0))
                      (if (< i np)
                        (recur (nth t 3) (inc i) (conj pbs [(nth t 1) (nth t 2) :implicit]) fbs)
                        (recur (nth t 3) (inc i) pbs (conj fbs [(nth t 1) (nth t 2) :default])))
                      [pbs fbs]))
        nf (count fbs)
        pvars (fn [depth] (mapv (fn [i] [:bvar (+ depth (- (- np 1) i))]) (range np)))
        self-ty (k/mk-app [:const tname levels] (pvars 0))
        rd (k/decl env1 (str tname ".rec"))]
    (reduce
     (fn [env i]
       (let [[fname fty _] (nth fbs i)
             ;; a field's type, as the constructor holds it, sits under the i fields before it and names none
             _ (when (some (fn [j] (k/has-loose-bvar? fty j)) (range i))
                 (err x "the type of field " fname " names another field"))
             F (k/lift fty (- i))                       ; over the parameters alone
             ctxp (mapv (fn [[n t]] [n t]) pbs)
             l (let [w (k/whnf env ctxp (k/infer env ctxp F))] (nth w 1))
             rlevels (if (= (count (:levels rd)) (inc (count lps))) (into [l] levels) levels)
             ;; under the parameters and self
             motive [:lam "x" (k/lift self-ty 1) (k/lift F 2) :default]
             minor (mk-lam fbs [:bvar (- (- nf 1) i)])
             value (mk-lam (conj pbs ["self" self-ty :default])
                           (k/mk-app [:const (str tname ".rec") rlevels]
                                     (concat (pvars 1) [motive (k/lift minor 1) [:bvar 0]])))
             type (mk-pi (conj pbs ["self" self-ty :default]) (k/lift F 1))]
         (add! env {:kind :def :name (str tname "." fname) :levels lps :type type :value value} x)))
     env1 (range nf))))

(defn- declare-def [env x opts0]
  (let [[_ nm & more] x
        [opts more] (split-opts more)
        [bv tf body] more
        opts (merge opts0 opts)
        sc (top-scope env opts)
        [scb bs] (elab-binders sc (parse-binders bv x))
        [T _] (elab-type* scb tf)
        [v _] (elab scb body T)]
    (check-pending! (:st sc) x)
    (add! env {:kind :def :name (str nm) :levels (mapv str (:levels opts)) :type (mk-pi bs T) :value (mk-lam bs v)} x)))

(defn- declare-axiom [env x opts0]
  (let [[_ nm & more] x
        [opts more] (split-opts more)
        [bv tf] more
        opts (merge opts0 opts)
        sc (top-scope env opts)
        [scb bs] (elab-binders sc (parse-binders bv x))
        [T _] (elab-type* scb tf)]
    (check-pending! (:st sc) x)
    (add! env {:kind :axiom :name (str nm) :levels (mapv str (:levels opts)) :type (mk-pi bs T)} x)))

(defn- declare-defrecs
  "functions by structural recursion over the types of one block: fns [{:name :target [x T] :varying bv :ret R
   :arms}], each over the fixed binders. Function i is λ fixed. Tᵢ.rec params motives minors, of type
   Π fixed (x : Tᵢ) varyingᵢ, Rᵢ; its motive is constant, so (rec sub a …) in an arm is the hypothesis for the
   recursive field sub applied to the varying arguments."
  [env x opts fixed fns]
  (let [sc (top-scope env opts)
        lps (mapv str (:levels opts))
        [scf fs] (elab-binders sc (parse-binders fixed x))
        specs (mapv (fn [f]
                      (let [[xn tf] (:target f)
                            [Tt _] (elab-type* scf tf)
                            info (ind-of scf Tt x)
                            [scv vs] (elab-binders scf (parse-binders (:varying f) x))
                            [Rt Rl] (elab-type* scv (:ret f))]
                        (assoc f :T Tt :info info :vs vs :R Rt :M (mk-pi vs Rt) :xname (str xn)
                               :l (reduce (fn [acc b] (k/limax (nth b 3) acc)) Rl (rseq vs)))))
                    fns)
        l (:l (first specs))
        _ (doseq [s specs]
            (when-not (k/level-equiv? l (:l s)) (err x "the functions of one block answer in one universe")))
        targets (into {}
                      (map (fn [s]
                             (let [nv (count (:vs s))]
                               [(:name (:info s))
                                {:M (:M s)
                                 :arms (:arms s)
                                 :body (fn [sc2 body depth]
                                         ;; the arm's body sits under the varying binders, re-bound at the arm
                                         (let [vs2 (vec (map-indexed (fn [j [n t bi]] [n (k/lift t depth j) bi]) (:vs s)))
                                               sc3 (reduce (fn [a [n t]] (push a n t)) sc2 vs2)
                                               [bt _] (elab sc3 body (k/lift (:R s) depth nv))]
                                           [(mk-lam vs2 bt) nil]))}]))
                           specs))]
    (reduce
     (fn [env s]
       (let [pre (rec-prefix scf (:info s) targets l x)
             _ (check-pending! (:st sc) x)]
         (add! env {:kind :def :name (str (:name s)) :levels lps
                    :type (mk-pi (conj (vec fs) [(:xname s) (:T s) :default]) (k/lift (:M s) 1))
                    :value (mk-lam fs pre)}
               x)))
     env specs)))

(defn- declare-defrec [env x opts0]
  (let [[_ nm & more] x
        [opts more] (split-opts more)
        [fixed target varying ret & arms] more]
    (declare-defrecs env x (merge opts0 opts) fixed
                     [{:name nm :target (vec target) :varying varying :ret ret :arms arms}])))

(defn- declare-defrec-mutual [env x opts0]
  (let [[_ & more] x
        [opts more] (split-opts more)
        [fixed & fns] more]
    (declare-defrecs env x (merge opts0 opts) fixed
                     (mapv (fn [[nm target varying ret & arms]]
                             {:name nm :target (vec target) :varying varying :ret ret :arms arms})
                           fns))))

(defn decl-name
  "the name a surface declaration declares (the first, for a mutual block)"
  [x]
  (case (str (first x))
    "mutual" (str (second (second x)))
    "defrec-mutual" (let [[_ & more] x [_ more] (split-opts more)] (str (first (second more))))
    (str (second x))))

(defn run-decl
  "env with the surface declaration x elaborated and checked by the kernel. opts: {:open [prefixes] :handlers
   {\"word\" (fn [env x opts] env')} for declaration words other namespaces add (theorem)}"
  [env x opts]
  (let [w (str (first x))]
    (try
      (case w
        "inductive" (declare-inductives env [(inductive-spec x)] opts)
        "mutual" (declare-inductives env (mapv inductive-spec (rest x)) opts)
        "structure" (declare-structure env x opts)
        "def" (declare-def env x opts)
        "axiom" (declare-axiom env x opts)
        "defrec" (declare-defrec env x opts)
        "defrec-mutual" (declare-defrec-mutual env x opts)
        (let [h (get (:handlers opts) w)]
          (when (nil? h) (err x "unknown declaration word " w))
          (h env x opts)))
      (catch :default e
        (if (:vsm/elab (ex-data e))
          (throw (ex-info (str (ex-message e) " [declaring " (decl-name x) "]") (ex-data e)))
          (throw e))))))

(defn run-decls
  "env with each surface declaration of xs, in order"
  ([env xs] (run-decls env xs {}))
  ([env xs opts] (reduce (fn [e x] (run-decl e x opts)) env xs)))

;; ── for the tactics ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn resolve-name
  "the constant a name means in env: itself, or under one of the open prefixes (nil: none)"
  [env nm open]
  (resolve-const {:env env :open (vec open)} nm))

(defn names-const?
  "does the term t name the constant nm"
  [t nm]
  (occurs? nm t))

(defn replace-consts
  "t with each constant whose name is a key of m replaced by its value there (a term of t's own context: it is
   raised as it goes under binders)"
  [t m]
  (let [go (fn go [t d]
             (case (nth t 0)
               :const (let [v (get m (nth t 1))] (if (some? v) (k/lift v d) t))
               :app [:app (go (nth t 1) d) (go (nth t 2) d)]
               (:lam :pi) [(nth t 0) (nth t 1) (go (nth t 2) d) (go (nth t 3) (inc d)) (k/bi-of t)]
               :let [:let (nth t 1) (go (nth t 2) d) (go (nth t 3) d) (go (nth t 4) (inc d))]
               t))]
    (go t 0)))

(defn- pi-arity
  "how many arguments a term of type t takes before its type is no function type"
  [env ctx t]
  (loop [t t ctx ctx n 0]
    (let [w (if (= :pi (nth t 0)) t (safe-whnf env ctx t))]
      (if (= :pi (nth w 0))
        (recur (nth w 3) (conj ctx [(nth w 1) (nth w 2)]) (inc n))
        n))))

(defn elab-apply
  "for the tactic `apply`: the form x applied to fresh arguments until its type is `target`. Answers {:term t :holes
   [[name type] …]}: t names each argument the target did not fix as the constant `name`, which the caller makes a goal
   of type `type` in the same context. opts as elab-term's."
  [env x target opts]
  (let [sc (top-scope env opts)
        st (:st sc)
        ctx (:ctx sc)
        [f0 fty0] (if (symbol? x) (head-of sc x) (elab sc x nil))
        n (pi-arity env ctx (tsubst @st fty0 0))
        m (pi-arity env ctx target)
        attempt (fn [cnt]
                  (let [snap @st
                        r (loop [ft f0 fty fty0 i 0 hs []]
                            (if (< i cnt)
                              (let [w (tsubst @st fty 0)
                                    w (if (= :pi (nth w 0)) w (safe-whnf env ctx w))]
                                (when (= :pi (nth w 0))
                                  (let [h (new-hole! st (nth w 2))]
                                    (recur [:app ft h] (k/instantiate (nth w 3) h) (inc i) (conj hs h)))))
                              (when (unify env st ctx fty target 0) [ft hs])))]
                    (when (nil? r) (reset! st snap))
                    r))
        r (some attempt (distinct (cons (max 0 (- n m)) (range (inc n)))))]
    (when (nil? r)
      (err x "cannot apply: its type " (k/show (tsubst @st fty0 0) 10) " does not end in the target " (k/show target 10)))
    (check-pending! st x)
    (let [[ft hs] r
          s @st
          open (filterv (fn [h] (nil? (:val (get (:tm s) (hole-name h))))) hs)]
      {:term (tsubst s ft 0)
       :holes (mapv (fn [h] [(hole-name h) (tsubst s (:type (get (:tm s) (hole-name h))) 0)]) open)})))
