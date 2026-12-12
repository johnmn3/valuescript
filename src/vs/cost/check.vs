(ns vs.cost.check
  "vs.cost.check — the certificate checker (type-system unit 7, docs/type-system/U7-cost-certificates.md §2.7).

   This file is the part of unit 7 a reader has to trust, so it is kept to 400 lines (test/vs/u7_check_rules_test.vs
   holds the ceiling; step 7's gate will, over the tree). A certificate is text, the lines of §2.6. `check` parses
   them, regenerates the constraints of rules R1–R12 (§2.4) from the certificate's own CIR and the axiom table, and
   SUBSTITUTES the stored solution into them. It never solves, searches or infers; it requires nothing of the
   analyzer or of vs.cost.infer.

   What a pass means: for the CIR in the certificate, under the axiom table named in its head and the callee bounds
   it lists, every stated bound is an upper bound by the rules, and every `cost claim` line follows from them. What it
   does not say: that the CIR is the compiled code's (unit 6's differential check and the measured pins tie those),
   or that a `cost callee` line is that callee's own bound (step 7's gate compares it with the callee's certificate).

   Numbers. A value is an exact non-negative rational [num den] in lowest terms, both parts at most 2^31 - 1, so a
   product of two parts is under 2^62 and a sum of two products under 2^63: no step here can overflow, whether long
   arithmetic wraps or throws (PLAN §3a). A part past the cap is refused (:overflow), never computed with."
  (:require [clojure.string :as str]
            [vs.cost.axioms :as axioms]))

;; ── exact arithmetic ────────────────────────────────────────────────────────────────────────────────────────────
(def ^:private cap 2147483647)

(defn- stop [why m] (throw (ex-info (str "vs.cost.check: " (name why)) {::stop (assoc m :why why)})))
(defn- gcd [a b] (if (= 0 b) a (recur b (rem a b))))

(defn rat
  "n/d in lowest terms, for 0 <= n and 0 < d; refused past the cap"
  [n d]
  (let [g (gcd n d) n (quot n g) d (quot d g)]
    (if (or (> n cap) (> d cap)) (stop :overflow {:num n :den d}) [n d])))

(defn r+ [[a b] [c d]] (rat (+ (* a d) (* c b)) (* b d)))
(defn r* [[a b] [c d]] (rat (* a c) (* b d)))
(defn r<= [[a b] [c d]] (<= (* a d) (* c b)))

;; a linear form c0 + Σ cv·|v|: {:const r :coef {name r}}, no zero coefficient kept
(defn lf [c m] {:const c :coef (into {} (remove (fn [[_ v]] (= 0 (first v))) m))})
(def zero (lf [0 1] {}))
(defn lf+ [x y] (lf (r+ (:const x) (:const y)) (merge-with r+ (:coef x) (:coef y))))
(defn lf* [r x] (lf (r* r (:const x)) (into {} (map (fn [[k v]] [k (r* r v)]) (:coef x)))))
(defn lf<=
  "x <= y term by term"
  [x y]
  (and (r<= (:const x) (:const y)) (every? (fn [[k v]] (r<= v (get (:coef y) k [0 1]))) (:coef x))))
(defn lf-zero? [x] (and (some? x) (lf<= x zero)))
(defn- lf-max [x y]
  (let [mx (fn [a b] (if (r<= a b) b a))] (lf (mx (:const x) (:const y)) (merge-with mx (:coef x) (:coef y)))))

;; ── the text of §2.6 ────────────────────────────────────────────────────────────────────────────────────────────
(defn- int-of [s]
  (cond (not (re-matches #"[0-9]+" s)) (stop (if (str/starts-with? s "-") :negative :syntax) {:text s})
        (or (> (count s) 10) (> (parse-long s) cap)) (stop :overflow {:text s})
        :else (parse-long s)))

(defn- rat-of [s]
  (let [i (str/index-of s "/")]
    (if (nil? i)
      [(int-of s) 1]
      (let [d (int-of (subs s (inc i)))] (if (= 0 d) (stop :syntax {:text s}) (rat (int-of (subs s 0 i)) d))))))

(defn lf-of
  "a linear form's text: the constant, then name:coefficient terms — `3 m:2 n:1/32`, the zero form `0`"
  [s]
  (let [[c & ts] (str/split s #" ")]
    (lf (rat-of c)
        (reduce (fn [m t]
                  (let [i (str/last-index-of t ":") k (when i (subs t 0 i))]
                    (if (or (nil? i) (= "" k) (contains? m k)) (stop :syntax {:text s}) (assoc m k (rat-of (subs t (inc i)))))))
                {} ts))))

(defn- claim-of [s]
  (let [[k r] (str/split s #" " 2)]
    (cond (and (nil? r) (contains? #{"no-alloc" "unboxed" "balanced"} k)) [(keyword k)]
          (and r (contains? #{"alloc" "sigma"} k)) [(keyword k) (lf-of r)]
          (and r (= "sink-only" k)) [:sink-only (int-of r)]
          :else (stop :syntax {:text s}))))

(defn- put [c ks v line] (if (some? (get-in c ks)) (stop :syntax {:line line}) (assoc-in c ks v)))

(defn parse
  "a certificate's lines as data: {:resources :axioms :cir :lp {var lf} :bounds {resource lf} :kept lf
   :callees {name {resource-or-kept lf}} :claims [claim …] :none [reason node]}. Throws on a line out of grammar"
  [text]
  (reduce
    (fn [c line]
      (let [[_ k r] (re-matches #"cost ([a-z0-9]+) (.+)" line)
            [a b d] (when r (str/split r #" " 3))
            rest2 (when b (if d (str b " " d) b))]
        (case k
          "v1" (let [[_ rs ax] (re-matches #"resources=([a-z0-9,]+) axioms=(sha256:[0-9a-f]{64})" r)]
                 (if rs (put (put c [:resources] (str/split rs #",") line) [:axioms] ax line) (stop :syntax {:line line})))
          "cir" (put c [:cir] (read-string r) line)
          "lp" (put c [:lp a] (lf-of (or rest2 "")) line)
          "bound" (put c [:bounds a] (lf-of (or rest2 "")) line)
          "kept" (if (= "blocks" a) (put c [:kept] (lf-of (or rest2 "")) line) (stop :syntax {:line line}))
          "callee" (put c [:callees a b] (lf-of (or d "")) line)
          "claim" (update c :claims conj (claim-of r))
          "none" (if (and b (nil? d) (re-matches #":[a-z-]+" a))
                   (put c [:none] [(keyword (subs a 1)) (int-of b)] line)
                   (stop :syntax {:line line}))
          (stop :syntax {:line line}))))
    {:lp {} :bounds {} :callees {} :claims []}
    (remove str/blank? (str/split-lines text))))

;; ── the CIR (§2.3): [N kind …], N the node's pre-order index ───────────────────────────────────────────────────
(defn- shape? [n]
  (and (vector? n) (integer? (first n))
       (let [[_ k a b] n c (count n)]
         (case k
           :var (and (= 3 c) (string? a))
           :const (and (= 3 c) (or (nil? a) (= :other a) (integer? a)))
           :let (and (= 5 c) (string? a))
           :if (= 5 c)
           :op (and (<= 4 c) (string? a) (vector? b) (= (count b) (- c 4)) (every? #{"raw" "box" "any"} b))
           :call (and (<= 3 c) (string? a))
           :loop (and (= 4 c) (vector? a) (every? (fn [p] (and (vector? p) (= 2 (count p)) (string? (first p)))) a))
           :recur true
           :fn (and (= 3 c) (vector? a) (every? string? a))
           :any (and (= 3 c) (string? a))
           false))))

(defn- kids
  "a node's children in evaluation order (a node out of shape has none: `nodes` refuses it)"
  [n]
  (when (shape? n)
    (let [[_ k a b c] n]
      (case k
        :let [b c] :if [a b c] :op (drop 4 n) :call (drop 3 n) :recur (drop 2 n)
        :loop (concat (map second a) [b])
        nil))))

(defn- nodes
  "the body's nodes in pre-order; refused unless the definition is [0 :defn name [param …] body], every node is in
   shape, and every index is its pre-order place"
  [cir]
  (let [[z k q ps body] (when (vector? cir) cir)
        ns (when (and (= 5 (count cir)) (= 0 z) (= :defn k) (string? q) (vector? ps) (every? string? ps)
                      (or (empty? ps) (apply distinct? ps)))
             (tree-seq (fn [n] (seq (kids n))) kids body))]
    (if (and ns (every? shape? ns) (= (map first ns) (range 1 (inc (count ns)))))
      (vec ns)
      (stop :cir-order {}))))

;; ── the rules (§2.4) ────────────────────────────────────────────────────────────────────────────────────────────
;; A row is {:rule :node :lhs term :rhs [term …]}: lhs >= Σ rhs. A term is [:c N], the cost of node N; [:p N |t|], the
;; potential of the loop at N times a size; [:ax axiom-row sizes]; [:callee bound sizes names]. A row with :zero
;; instead of :rhs requires those terms to sum to the zero form (R9); a row with neither can never hold (R11).
(def ^:private one (lf [1 1] {}))

(defn- size
  "|x| of an argument: a parameter's size, a non-negative integer constant's value; nil for anything else"
  [params sh [_ k a]]
  (cond (and (= :var k) (contains? params a) (not (contains? sh a))) (lf [0 1] {a [1 1]})
        (and (= :const k) (integer? a)) (if (> a cap) (stop :overflow {:const a}) (lf [(if (< a 0) 0 a) 1] {}))
        :else nil))

(defn- recurs
  "the :recur nodes under n that belong to the loop n is the body of: a nested loop keeps its own"
  [n]
  (filter (fn [m] (= :recur (second m))) (tree-seq (fn [m] (and (not= :loop (second m)) (seq (kids m)))) kids n)))

(defn- tails
  "the tail-position leaves of n, through :if branches and :let bodies; nil when a :let on the way rebinds nm"
  [nm n]
  (let [[_ k a b c] n]
    (case k
      :if (let [x (tails nm b) y (tails nm c)] (when (and x y) (concat x y)))
      :let (when (not= a nm) (tails nm c))
      [n])))

(defn- counted
  "[rule |t|] when the loop counts a parameter up from a constant (R7) or walks a parameter's seq (R8); else nil.
   `sh` holds the names bound around the loop"
  [params sh [_ _ binds body]]
  (let [[nm init] (first binds)
        [_ bk g x] body
        inner (into sh (map first binds))
        par (fn [sh [_ k a]] (when (and (= :var k) (contains? params a) (not (contains? sh a))) a))
        op? (fn [n o argc] (and (= :op (second n)) (= o (nth n 2)) (= (+ 4 argc) (count n))))
        me? (fn [[_ k a]] (and (= :var k) (= a nm)))
        steps? (fn [o]                                    ;; every recur of this loop: a tail of x, stepping nm by o
                 (let [ts (tails nm x)]
                   (and ts (every? (fn [r] (and (some (fn [t] (= (first t) (first r))) ts)
                                                (< 2 (count r)) (op? (nth r 2) o 1) (me? (nth (nth r 2) 4))))
                                   (recurs body)))))]
    (when (and nm (= :if bk) (apply distinct? (map first binds)))
      (cond
        (and (= :const (second init)) (integer? (nth init 2)) (<= 0 (nth init 2))
             (op? g "<" 2) (me? (nth g 4)) (steps? "inc"))
        (let [t (nth g 5) k (when (op? t "quot" 2) (nth t 5))]
          (cond (par inner t) [:R7 (lf [0 1] {(par inner t) [1 1]})]
                (and k (par inner (nth t 4)) (= :const (second k)) (integer? (nth k 2)) (< 0 (nth k 2)) (<= (nth k 2) cap))
                [:R7 (lf [0 1] {(par inner (nth t 4)) (rat 1 (nth k 2))})]))
        (and (op? init "seq" 1) (par sh (nth init 4)) (me? g) (steps? "next"))
        [:R8 (lf [0 1] {(par sh (nth init 4)) [1 1]})]))))

(defn- rows
  "the constraints of node n and of everything under it, the children's first"
  [ctx sh n]
  (let [[i k a b c] n
        params (:params ctx)
        sub (fn [sh m] (rows ctx sh m))
        cs (fn [xs] (mapv (fn [x] [:c (first x)]) xs))
        sizes (fn [xs] (mapv (fn [x] (size params sh x)) xs))
        row (fn [rule rhs] {:rule rule :node i :lhs [:c i] :rhs rhs})]
    (case k
      (:var :const) nil                                                       ;; R1: every value is >= 0 as parsed
      :any [{:rule :R11 :node i}]
      :fn [(row :R10 [[:ax (axioms/row "fn" []) []]])]
      :let (concat (sub sh b) (sub (conj sh a) c) [(row :R3 (cs [b c]))])
      :if (concat (sub sh a) (sub sh b) (sub sh c) [(row :R4 (cs [a b])) (row :R4 (cs [a c]))])
      :recur (concat (mapcat (fn [x] (sub sh x)) (drop 2 n)) [(row :R6 (cs (drop 2 n)))])
      :op (let [xs (drop 4 n)]
            (concat (mapcat (fn [x] (sub sh x)) xs) [(row :R2 (into [[:ax (axioms/row a b) (sizes xs)]] (cs xs)))]))
      :call (let [xs (drop 3 n)                                               ;; R5; a self call is R12
                  names (if (= a (:self ctx)) (:names ctx) (mapv (fn [j] (str "$" j)) (range (count xs))))
                  sig (if (= a (:self ctx)) (:bounds ctx) (get (:callees ctx) a))]
              (concat (mapcat (fn [x] (sub sh x)) xs)
                      [(row (if (= a (:self ctx)) :R12 :R5) (into [[:callee sig (sizes xs) names]] (cs xs)))]))
      :loop (let [inits (map second a)
                  in (into sh (map first a))
                  [_ bk g x y] b
                  t (counted params sh n)
                  [z e] (cond (not= :if bk) [[b] nil]                        ;; R9: the part that repeats, the exit
                              (empty? (recurs y)) [[g x] y]
                              (empty? (recurs x)) [[g y] x]
                              :else [[b] nil])]
              (concat (mapcat (fn [x s] (sub s x)) inits (reductions conj sh (map first a)))
                      (sub in b)
                      (if t
                        [{:rule (first t) :node i :lhs [:p i one] :rhs (cs [g x])}
                         (row (first t) (into [[:p i (second t)]] (cs (concat [g y] inits))))]
                        [{:rule :R9 :node i :zero (cs z)}
                         (row :R9 (cs (concat (when e [e]) inits)))]))))))

;; ── substitution ────────────────────────────────────────────────────────────────────────────────────────────────
(def ^:private resources                       ;; a resource's variable prefixes and its fields of an axiom row
  [["blocks" {:c "c." :p "p." :A :blocks :B :size}]
   ["c15" {:c "b." :p "q." :A :c15 :B :c15-size}]])

(defn- q [x] (cond (nil? x) [0 1] (integer? x) (rat x 1) :else (rat (first x) (second x))))

(defn- weigh
  "Σ wᵢ·|xᵢ|: a positive weight on an argument that has no size is no bound (R2, R5)"
  [ws sizes]
  (reduce (fn [acc [w s]] (cond (= 0 (first w)) acc (nil? s) (stop :constraint {:detail :size}) :else (lf+ acc (lf* w s))))
          zero (map vector ws sizes)))

(defn- term [lp res name [k a b c]]
  (let [v (fn [pre] (or (get lp (str pre a)) (stop :missing-var {:var (str pre a)})))]
    (case k
      :c (v (:c res))
      :p (if (seq (:coef (v (:p res)))) (stop :constraint {:detail :potential :var (str (:p res) a)}) (lf* (:const (v (:p res))) b))
      :ax (if (or (nil? a) (nil? (get a (:A res))))
            (stop :constraint {:detail :no-axiom})
            (lf+ (lf (q (get a (:A res))) {}) (weigh (map q (get a (:B res))) b)))
      :callee (let [f (get a name)]
                (if (or (nil? f) (not (every? (set c) (keys (:coef f)))))
                  (stop :constraint {:detail :callee})
                  (lf+ (lf (:const f) {}) (weigh (map (fn [nm] (get (:coef f) nm [0 1])) c) b)))))))

(defn- broken
  "nil when the row holds of the solution in this resource, else the refusal"
  [lp res name {:keys [rule node lhs rhs] z :zero}]
  (try
    (let [sum (fn [ts] (reduce lf+ zero (map (fn [t] (term lp res name t)) ts)))
          bad (fn [m] (merge {:why :constraint :rule rule :node node :resource name} m))]
      (cond z (let [s (sum z)] (when-not (lf-zero? s) (bad {:rhs s})))
            (nil? rhs) (bad {})
            :else (let [l (term lp res name lhs) r (sum rhs)] (when-not (lf<= r l) (bad {:lhs l :rhs r})))))
    (catch :default e
      (if-let [s (::stop (ex-data e))] (merge {:rule rule :node node :resource name} s) (throw e)))))

;; ── what the result may keep (§2.4a): the tail rule ─────────────────────────────────────────────────────────────
(defn- kept
  "an upper bound on the blocks of the call's own that its result holds, or nil when unknown: a constant, a parameter
   and a :recur hold none; a let's local what its init holds (`sh`, name -> that), a loop's local `all`; an op holds
   its row's :kept, and what its arguments hold when the row says its result :holds them; a callee its `cost callee
   … kept` form and what its arguments hold; anything else may hold all the call allocated (`all`, its blocks bound,
   nil when it has none), which also caps a sum that passes it"
  [ctx sh all n]
  (let [[_ k a b c] n
        with (fn [own xs]
               (let [s (reduce (fn [acc x] (let [kx (kept ctx sh all x)] (when (and acc kx) (lf+ acc kx)))) own xs)]
                 (if (and s all (not (lf<= s all))) all s)))]
    (case k
      (:const :recur) zero
      :var (cond (contains? sh a) (get sh a) (contains? (:params ctx) a) zero :else all)
      :let (kept ctx (assoc sh a (kept ctx sh all b)) all c)
      :loop (kept ctx (into sh (map (fn [[nm]] [nm all]) a)) all b)
      :if (let [x (kept ctx sh all b) y (kept ctx sh all c)] (when (and x y) (lf-max x y)))
      :op (let [r (axioms/row a b)]
            (cond (or (nil? r) (nil? (:kept r))) all
                  (:holds r) (with (lf (q (:kept r)) {}) (drop 4 n))
                  :else (lf (q (:kept r)) {})))
      :call (let [f (when (not= a (:self ctx)) (get (get (:callees ctx) a) "kept"))
                  xs (drop 3 n)]
              (if f
                (with (lf+ (lf (:const f) {})
                           (weigh (map (fn [j] (get (:coef f) (str "$" j) [0 1])) (range (count xs)))
                                  (map (fn [x] (size (:params ctx) sh x)) xs)))
                      xs)
                all))
      all)))

(defn- pure?
  "every op has an axiom row and every callee a kept form: nothing the table does not describe can hold a block"
  [ctx ns]
  (every? (fn [[_ k a b]]
            (case k
              :any false
              :op (some? (axioms/row a b))
              :call (or (= a (:self ctx)) (some? (get (get (:callees ctx) a) "kept")))
              true))
          ns))

;; ── claims (§2.1) ───────────────────────────────────────────────────────────────────────────────────────────────
(defn- claim-fails
  "nil when the certificate proves the claim, else why not"
  [c ns rws lp res [k x :as claim]]
  (let [b (get (:bounds c) "blocks") b15 (get (:bounds c) "c15")
        no (fn [why] {:why :claim :claim claim :detail why})]
    (case k
      :no-alloc (when-not (and (lf-zero? b) (lf-zero? b15)) (no :exceeds))
      :alloc (when-not (and b (lf<= b x)) (no (if b :exceeds :no-bound)))
      :unboxed (when (some (fn [n] (and (= :op (second n)) (some #{"box"} (nth n 3)))) ns) (no :boxed))
      :balanced (when-not (:kept c) (no :no-kept))
      :sigma (no :no-sigma-counter)
      :sink-only                               ;; every op, call and closure outside the sink's subtree costs nothing
      (let [sink (some (fn [n] (when (= x (first n)) n)) ns)
            in (when sink (set (map first (tree-seq (fn [n] (seq (kids n))) kids sink))))
            own (fn [r] (and (contains? #{:R2 :R5 :R10 :R12} (:rule r)) (not (contains? in (:node r)))))]
        (cond (or (nil? sink) (nil? b)) (no :no-bound)
              (every? (fn [r] (every? (fn [[name rs]] (lf-zero? (term lp rs name (first (:rhs r))))) res))
                      (filter own rws)) nil
              :else (no :exceeds))))))

;; ── the check ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn- check*
  [text]
  (let [c (parse text)
        ns (nodes (:cir c))
        [_ _ self ps body] (:cir c)
        ctx {:params (set ps) :names ps :self self :bounds (:bounds c) :callees (:callees c)}
        _ (when (not= (:axioms c) (axioms/axioms-id)) (stop :axioms {:named (:axioms c) :table (axioms/axioms-id)}))
        bounded? (nil? (:none c))
        res (filter (fn [[name _]] (some #{name} (:resources c))) resources)   ;; `blocks`, or `blocks` and `c15`
        _ (when (or (not (contains? #{["blocks"] ["blocks" "c15"]} (:resources c)))
                    (not (every? (set (:resources c)) (keys (:bounds c))))
                    (and (not bounded?)
                         (or (seq (:lp c)) (seq (:bounds c)) (not (some (fn [n] (= (second (:none c)) (first n))) ns)))))
            (stop :syntax {:detail :head}))
        rws (when bounded? (rows ctx #{} body))
        bad (when bounded?
              (concat
                (for [[name rs] res n ns :when (nil? (get (:lp c) (str (:c rs) (first n))))]
                  {:why :missing-var :var (str (:c rs) (first n))})
                (for [[name rs] res r rws :let [x (broken (:lp c) rs name r)] :when x] x)
                (for [[name rs] res                                           ;; (6): the bound is C(1)
                      :let [b (get (:bounds c) name) c1 (get (:lp c) (str (:c rs) 1))]
                      :when (not (and b c1 (= b c1)))]
                  {:why :bound :resource name :bound b :lp c1})))
        all (when bounded? (get (:bounds c) "blocks"))
        k (when (pure? ctx ns) (try (kept ctx {} all body) (catch :default _ nil)))
        bad (concat bad
                    (when (and (:kept c) (not (and k (lf<= k (:kept c))))) [{:why :bound :resource "kept" :bound (:kept c) :lp k}])
                    (when (empty? bad) (keep (fn [cl] (claim-fails c ns rws (:lp c) res cl)) (:claims c))))]
    (if (seq bad)
      {:ok false :refused (vec bad)}
      (merge {:ok true :claims (:claims c) :kept (:kept c)}
             (if bounded? {:bound all :c15 (get (:bounds c) "c15") :sigma nil} {:none (:none c)})))))

(defn check
  "a certificate's verdict: {:ok true :bound lf :c15 lf-or-nil :kept lf-or-nil :sigma nil :claims […]} (:c15 the
   class-15 bound in bytes, nil when the certificate lists `blocks` alone), for a `cost none` certificate {:ok true
   :none [reason node] :kept … :claims […]}, or {:ok false :refused [{:why w …} …]} with w one of :syntax :negative
   :overflow :axioms :cir-order :missing-var :constraint :bound :claim"
  [text]
  (try (check* text)
       (catch :default e
         {:ok false :refused [(or (::stop (ex-data e)) {:why :syntax :detail (str e)})]})))

(defn check-record
  "the same over a record file's text: its `cost` lines; a record with none answers {:ok true :none :absent}"
  [raw]
  (let [ls (filter (fn [l] (str/starts-with? l "cost ")) (str/split-lines raw))]
    (if (empty? ls) {:ok true :none :absent} (check (str/join "\n" ls)))))

(defn cert-of
  "a program definition's certificate: its var's :vs.cost/cert metadata (§2.6)"
  [v]
  (:vs.cost/cert (meta v)))
