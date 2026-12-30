(ns vs.cost.check
  "vs.cost.check — the certificate checker (type-system unit 7, docs/type-system/U7-cost-certificates.md §2.7).
   The part of unit 7 a reader has to trust, so kept to 400 lines (test/vs/u7_check_rules_test.vs holds the ceiling).
   A certificate is text, the lines of §2.6. `check` parses them, regenerates the constraints of rules R1–R12 (§2.4)
   and S1–S8 (§2.4b) from the certificate's own CIR and the axiom table, re-derives its stated domain (§2.8 (B)), and
   SUBSTITUTES the stored solution into them. It never solves, searches or infers; it requires nothing of the analyzer
   or of vs.cost.infer. A pass means: for the certificate's CIR, under the axiom table its head names and the callee bounds it lists,
   every stated bound is an upper bound by the rules and every `cost claim` line follows. Not: that the CIR is the
   compiled code's (unit 6's differential check and the measured pins tie those), or that a `cost callee` line is
   that callee's own bound (step 7's gate compares it with the callee's certificate).
   Numbers are exact non-negative rationals [num den] in lowest terms, both parts at most 2^31 - 1: a product of two
   parts is under 2^62, a sum of two under 2^63, so no step overflows whether long arithmetic wraps or throws (PLAN
   §3a). A part past the cap is refused (:overflow), never computed with."
  (:require [clojure.string :as str]
            [vs.cost.axioms :as axioms]))

;; ── exact arithmetic ────────────────────────────────────────────────────────────────────────────────────────────
(def ^:private cap 2147483647)

(defn- stop [why m] (throw (ex-info (str "vs.cost.check: " (name why)) {::stop (assoc m :why why)})))  (defn- gcd [a b] (if (= 0 b) a (recur b (rem a b))))
(defn rat [n d]                                 ;; n/d in lowest terms, for 0 <= n and 0 < d; refused past the cap
  (let [g (gcd n d) n (quot n g) d (quot d g)] (if (or (> n cap) (> d cap)) (stop :overflow {:num n :den d}) [n d])))
(defn r+ [[a b] [c d]] (rat (+ (* a d) (* c b)) (* b d)))
(defn r* [[a b] [c d]] (rat (* a c) (* b d)))  (defn r<= [[a b] [c d]] (<= (* a d) (* c b)))

;; a linear form c0 + Σ cv·|v|: {:const r :coef {name r}}, no zero coefficient kept
(defn lf [c m] {:const c :coef (into {} (remove (fn [[_ v]] (= 0 (first v))) m))})  (def zero (lf [0 1] {}))
(defn lf+ [x y] (lf (r+ (:const x) (:const y)) (merge-with r+ (:coef x) (:coef y))))
(defn lf* [r x] (lf (r* r (:const x)) (into {} (map (fn [[k v]] [k (r* r v)]) (:coef x)))))
(defn lf<= [x y]                                ;; x <= y term by term
  (and (r<= (:const x) (:const y)) (every? (fn [[k v]] (r<= v (get (:coef y) k [0 1]))) (:coef x))))
(defn lf-zero? [x] (and (some? x) (lf<= x zero)))
(defn- lf-max [x y] (let [mx (fn [a b] (if (r<= a b) b a))] (lf (mx (:const x) (:const y)) (merge-with mx (:coef x) (:coef y)))))
(defn- lf-x [x y]                               ;; x times y: a product of sizes is a monomial, "l,n" for |l|·|n| (vs.cost.infer mono)
  (reduce lf+ (lf* (:const x) y) (for [[k r] (:coef x)] (lf [0 1] (into {k (r* r (:const y))} (for [[j t] (:coef y)] [(str/join "," (sort (concat (str/split k #",") (str/split j #",")))) (r* r t)]))))))

;; ── the text of §2.6 ────────────────────────────────────────────────────────────────────────────────────────────
(defn- int-of [s]
  (cond (not (re-matches #"[0-9]+" s)) (stop (if (str/starts-with? s "-") :negative :syntax) {:text s})
        (or (> (count s) 10) (> (parse-long s) cap)) (stop :overflow {:text s})
        :else (parse-long s)))
(defn- rat-of [s]
  (let [i (str/index-of s "/") d (when i (int-of (subs s (inc i))))]
    (cond (nil? i) [(int-of s) 1] (= 0 d) (stop :syntax {:text s}) :else (rat (int-of (subs s 0 i)) d))))
(defn lf-of [s]                    ;; a linear form's text: the constant, then name:coefficient terms — `3 m:2 n:1/32`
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
  [text] (reduce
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
          "callee" (if (= "dom" b)                                ;; `cost callee q dom $j kind`: q's stated domain
                     (let [[j kd & more] (str/split (or d "") #" ")] (if (and kd (nil? more) (re-matches #"\$[0-9]+" j)) (put c [:cdom a j] kd line) (stop :syntax {:line line})))
                     (put c [:callees a b] (lf-of (or d "")) line))
          "dom" (if (and b (nil? d)) (put c [:dom a] b line) (stop :syntax {:line line}))   ;; `cost dom p kind` (§2.8 (B))
          "fields" (put c [:fields (str "record/" a)] (if rest2 (str/split rest2 #" ") []) line)   ;; `cost fields q :a :b`, record q's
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
           :const (and (= 3 c) (or (nil? a) (string? a) (#{:other :kw :true :false} a) (integer? a)))
           :let (and (= 5 c) (string? a))
           :if (= 5 c)
           :op (and (<= 4 c) (string? a) (vector? b) (= (count b) (- c 4)) (every? #{"raw" "box" "any"} b))
           :call (and (<= 3 c) (string? a))
           :loop (and (= 4 c) (vector? a) (every? (fn [p] (and (vector? p) (= 2 (count p)) (string? (first p)))) a))
           :recur true
           :fn (and (= 3 c) (vector? a) (every? string? a))
           :any (and (= 3 c) (string? a))
           false))))

(defn- kids [n]                     ;; a node's children in evaluation order (none out of shape: `nodes` refuses it)
  (when (shape? n) (let [[_ k a b c] n] (case k :let [b c] :if [a b c] :op (drop 4 n) :call (drop 3 n) :recur (drop 2 n)
                                          :loop (concat (map second a) [b]) nil))))

(defn- nodes
  "the body's nodes in pre-order; refused unless the definition is [0 :defn name [param …] body], every node is in
   shape, every index is its pre-order place, and no two binders (parameters, let and loop locals) share a name" [cir]
  (let [[z k q ps body] (when (vector? cir) cir)
        ns (when (and (= 5 (count cir)) (= 0 z) (= :defn k) (string? q) (vector? ps) (every? string? ps))
             (tree-seq (fn [n] (seq (kids n))) kids body))
        bs (fn [] (concat ps (mapcat (fn [[_ k a]] (case k :let [a] :loop (map first a) nil)) ns)))]
    (if (and ns (every? shape? ns) (= (map first ns) (range 1 (inc (count ns)))) (apply distinct? "" (bs)))
      (vec ns) (stop :cir-order {}))))

;; ── the rules (§2.4) ────────────────────────────────────────────────────────────────────────────────────────────
;; A row is {:rule :node :lhs term :rhs [term …]}: lhs >= Σ rhs. A term is [:c N], the cost of node N; [:p N |t|], the
;; potential of the loop at N times a size; [:ax axiom-row sizes]; [:callee bound sizes names]. A row with :zero
;; instead of :rhs requires those terms to sum to the zero form (R9); a row with neither can never hold (R11).
(def ^:private one (lf [1 1] {}))
(defn- size [params sh [_ k a]]     ;; |x|: a parameter's size, a non-negative integer constant's value, else nil
  (cond (and (= :var k) (contains? params a) (not (contains? sh a))) (lf [0 1] {a [1 1]})
        (and (= :const k) (integer? a)) (if (> a cap) (stop :overflow {:const a}) (lf [(if (< a 0) 0 a) 1] {}))
        :else nil))

(defn- recurs [n]                  ;; the :recur nodes of the loop n is the body of: a nested loop keeps its own
  (filter (fn [m] (= :recur (second m))) (tree-seq (fn [m] (and (not= :loop (second m)) (seq (kids m)))) kids n)))

(defn- tails [nm n]                ;; n's tail leaves through :if branches and :let bodies; nil past a :let of nm
  (let [[_ k a b c] n]
    (case k :if (let [x (tails nm b) y (tails nm c)] (when (and x y) (concat x y))) :let (when (not= a nm) (tails nm c)) [n])))

;; [rule |t|] when the loop counts a parameter up from a constant (R7) or walks a parameter's seq (R8); else nil
(defn- counted [params sh [_ _ binds body]]      ;; `sh`: the names bound around the loop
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

;; ── what the runtime allocates for a call (§2.4b): S1-S7 ────────────────────────────────────────────────────────
(defn- leaves [[_ k _ b c :as n]]               ;; the nodes whose value may be n's (a :recur has none)
  (case k :if (concat (leaves b) (leaves c)) :let (leaves c) :loop (leaves b) :recur nil [n]))
(defn- num? [ctx [_ k a b]]                     ;; may answer a number from raw flight (S6)
  (case k :const (and (integer? a) (not (<= -1024 a 65535))) :var (not (contains? (:held ctx) a))
          :op (= "number" (:answers (axioms/row a b))) false))
(defn- heap? [ctx [_ k a b]]                    ;; may answer a heap value, which a closing scope keeps (S1)
  (case k :const (str/starts-with? (str a) "#'") :recur false :var (not (contains? (:raws ctx) a)) :op (nil? (:answers (axioms/row a b)))
          :call (not= a (:self ctx)) true))
;; whether every value the definition answers is a number made in raw flight: an integer constant, an op whose row
;; answers a number, a local all of whose sources are (a let's init; a loop's init and its recurs' args — a local bound to a
;; parameter may answer its box, §5 probes 14-15); a self call answers what the rest do. Its box is the call shape's (§2.7)
(defn- fresh? [src seen [_ k a b]]
  (case k :const (integer? a) :op (= "number" (:answers (axioms/row a b)))
          :var (or (contains? seen a) (and (contains? src a) (every? (fn [x] (fresh? src (conj seen a) x)) (get src a)))) false))
(defn- raw? [c body] (let [ls (remove (fn [[_ k a]] (and (= :call k) (= a (:self c)))) (leaves body))] (boolean (and (seq ls) (every? (fn [n] (fresh? (:src c) #{} n)) ls)))))
(defn- arg? [ctx [_ k :as x]]                   ;; may call argument x be a raw number its call boxes for the callee (S7)
  (case k :const (num? ctx x) :var (and (num? ctx x) (fresh? (:src ctx) #{} x)) false))
;; ctx and what S1-S7 read: :held, the parameters and the names an op takes in a handle or as anything; :raws, those
;; some op takes raw and none holds; :src, each local's sources; :raw, raw?; :boxed, unless :raw, the leaves that may answer a raw number; :heap
(defn- facts [ctx ns body]
  (let [at (fn [rs] (set (for [[_ k _ reps & xs] ns :when (= :op k) [r [_ xk nm]] (map vector reps xs)
                               :when (and (contains? rs r) (= :var xk))] nm)))
        add (fn [m [nm x]] (update m nm conj x))
        src (reduce (fn [m [_ k a b]] (case k :let (add m [a b]) :loop (reduce add (reduce add m a)
                                                                         (mapcat (fn [r] (map (fn [[nm] x] [nm x]) a (drop 2 r))) (recurs b))) m)) {} ns)
        c (assoc ctx :held (into (at #{"any" "box"}) (:params ctx)) :src src)
        c (assoc c :raws (reduce disj (at #{"raw"}) (:held c)))
        c (assoc c :raw (raw? c body))]
    (assoc c :boxed (if (:raw c) #{} (set (map first (filter (fn [n] (num? c n)) (leaves body)))))
             :heap (some (fn [n] (heap? c n)) (leaves body)))))
(defn raw-result? [cir] (:raw (facts {:params (set (nth cir 3)) :self (nth cir 2)} (nodes cir) (nth cir 4))))   ;; vs.cost.pin's
;; the S-rule terms node n's rows carry: S1 a kept value's share of a keep block (an op whose result holds its args, a
;; call, a loop that may answer a heap value), S2 a loop's carry scope, S3 the in-place builder of a held local seeded by
;; [] or a local, S4 a let's drop of a fresh init, S5 a recur's supersession, S6 a raw number's box in the body, S7 a raw
;; number's box as a call's argument (arg?); σ (U7 §7 Q1) `sigma/node` at every node, `sigma/entry` at the root
(defn- scope [ctx sh [i k a b :as n]]
  (let [ax (fn [op reps & s] [:ax (axioms/row op reps) (vec s)])
        row-of (fn [[_ xk o r]] (when (= :op xk) (axioms/row o r)))
        held (fn [[nm]] (not (contains? (:raws ctx) nm)))]
    (concat
      [(ax "sigma/node" [])] (when (= 1 i) [(ax "sigma/entry" [])]) (when (contains? (:boxed ctx) i) [(ax "scope/box" [])])
      (case k
        :op (when (:holds (axioms/row a b)) [(ax "scope/keep" [])])
        :call (concat (when (or (not= a (:self ctx)) (:heap ctx)) [(ax "scope/keep" [])])
                      (for [x (drop 3 n) :when (arg? ctx x)] (ax "scope/box" [])))
        :let (when (or (= :call (second b)) (:fresh (row-of b))) [(ax "scope/drop" [])])
        :recur (for [x (drop 2 n) :when (:holds (row-of x))] (ax "scope/supersede" []))
        :loop (concat (when (some held a) [(ax "scope/carry" [])])
                      (for [[_ [_ xk xa xr :as x] :as p] a :when (and (held p) (or (= :var xk) (#{["vector" []] ["map" []]} [xa xr])))]
                        (cond (= :var xk) (ax "scope/builder" ["any"] (size (:params ctx) sh x)) (= "map" xa) (ax "scope/map-builder" []) :else (ax "scope/builder" [])))
                      (when (some (fn [m] (heap? ctx m)) (leaves n)) [(ax "scope/keep" [])]))
        nil))))

(defn- kind [c [_ k a b x]]   ;; a parameter's stated kind, a let's name's (:ldom: its init's, check*), an if's whose arms agree, a literal's
  (case k :var (get (:dom c) a (get (:ldom c) a)) :if (let [y (kind c b)] (when (= y (kind c x)) y)) :op (cond (#{"vector" "map"} a) a (= "record" a) (str "record/" (get x 2)) (= "deref-atom" a) (let [y (kind c x)] (when (and y (str/starts-with? y "atom/")) (subs y 5)))) nil))
(defn- tv [c [_ k a b d]] (case k :const (#{:true :false} a) :if ({:true (tv c b) :false (tv c d)} (tv c a)) :op (let [r (axioms/row a b) y (kind c d)] (cond (some #{y} (:true-of r)) :true (some #{y} (:false-of r)) :false)) nil))   ;; a test's value its receiver's stated kind decides (a row's :true-of, :false-of), else nil
(defn- arms [c [_ k a b d :as n]] (let [t (when (= :if k) (tv c a))] (remove (fn [m] (= m ({:true d :false b} t))) (kids n))))   ;; kids, less the arm a decided test never runs
;; a callee bound's factors at a call: names ("$j", or a self call's parameters) the arguments' sizes; "@j" argument j's
;; callee bounds when it is a definition's value ("#'q", vs.cost.infer cir-walk), whose constant bound a call of it costs
(defn- vals-of [ctx sh xs names] (into (zipmap names (map (fn [x] (size (:params ctx) sh x)) xs)) (keep-indexed (fn [j [_ xk xa]] (when (and (= :const xk) (string? xa) (str/starts-with? xa "#'")) [(str "@" j) (get (:callees ctx) (subs xa 2))])) xs)))
(defn- rows [ctx sh n]             ;; the constraints of n and everything under it, the children's first
  (let [[i k a b c] n
        params (:params ctx)
        sub (fn [sh m] (rows ctx sh m))
        cs (fn [xs] (mapv (fn [x] [:c (first x)]) xs))
        sizes (fn [xs] (mapv (fn [x] (size params sh x)) xs))
        row (fn [rule rhs] {:rule rule :node i :lhs [:c i] :rhs (into (vec rhs) (scope ctx sh n))})]
    (case k
      (:var :const) [(row :R1 [])]                                             ;; R1: a value is >= 0, S6 and σ
      :any [{:rule :R11 :node i}]
      :fn [(row :R10 [[:ax (axioms/row "fn" []) []]])]
      :let (concat (sub sh b) (sub (conj sh a) c) [(row :R3 (cs [b c]))])
      :if (let [xs (rest (arms ctx n))] (concat (mapcat (fn [m] (sub sh m)) (cons a xs)) (map (fn [m] (row :R4 (cs [a m]))) xs)))   ;; R4, an arm a decided test runs
      :recur (concat (mapcat (fn [x] (sub sh x)) (drop 2 n)) [(row :R6 (cs (drop 2 n)))])
      :op (let [xs (drop 4 n)]
            (concat (mapcat (fn [x] (sub sh x)) xs) [(row :R2 (into [[:ax (axioms/row a b) (sizes xs)]] (cs xs)))]))
      :call (let [xs (drop 3 n) pc (str/starts-with? a "@") g (lf [0 1] {a [1 1]})   ;; R5; R12 a self call; THE PARAMETER CALL its row and @g
                  vs (vals-of ctx sh xs (if (= a (:self ctx)) (:names ctx) (map (fn [j] (str "$" j)) (range (count xs)))))
                  sig (cond (= a (:self ctx)) (:bounds ctx) pc (zipmap ["blocks" "c15" "sigma"] (repeat g)) :else (get (:callees ctx) a))]
              (concat (mapcat (fn [x] (sub sh x)) xs)
                      [(row (if (= a (:self ctx)) :R12 :R5) (into (if pc [[:callee sig (assoc vs a g)] [:ax (axioms/row "call/value" []) []]] [[:callee sig vs]]) (cs xs)))]))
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
                        [{:rule (first t) :node i :lhs [:p i one] :rhs (conj (cs [g x]) [:ax (axioms/row "sigma/node" []) []])}
                         (row (first t) (into [[:p i (second t)]] (cs (concat [g y] inits))))]
                        [{:rule :R9 :node i :zero (cs z)}
                         (row :R9 (cs (concat (when e [e]) inits)))]))))))

;; ── substitution ────────────────────────────────────────────────────────────────────────────────────────────────
(def ^:private resources                       ;; a resource's variable prefixes and its fields of an axiom row
  [["blocks" {:c "c." :p "p." :A :blocks :B :size}] ["c15" {:c "b." :p "q." :A :c15 :B :c15-size}] ["sigma" {:c "s." :p "r." :A :sigma :B :sigma-size}]])

(defn- q [x] (cond (nil? x) [0 1] (integer? x) (rat x 1) :else (rat (first x) (second x))))

(defn- weigh [ws sizes]            ;; Σ wᵢ·|xᵢ|: a positive weight on an argument that has no size is no bound
  (reduce (fn [acc [w s]] (cond (= 0 (first w)) acc (nil? s) (stop :constraint {:detail :size}) :else (lf+ acc (lf* w s))))
          zero (map vector ws sizes)))

(defn- term [lp res name [k a b c]]
  (let [v (fn [pre] (or (get lp (str pre a)) (stop :missing-var {:var (str pre a)})))]
    (case k
      :c (v (:c res))
      :p (lf-x (v (:p res)) b)
      :ax (if (or (nil? a) (nil? (get a (:A res))))
            (stop :constraint {:detail :no-axiom})
            (lf+ (lf (q (get a (:A res))) {}) (weigh (map q (get a (:B res))) b)))
      :callee (let [f (get a name) v (fn [nm] (let [x (get b nm) x (if (:const x) x (let [y (get x name)] (when (empty? (:coef y)) y)))] (or x (stop :constraint {:detail (if (str/starts-with? nm "@") :callee :size)}))))]
                (if (nil? f) (stop :constraint {:detail :callee})       ;; a term its monomial's factors' product (vals-of)
                  (reduce lf+ (lf (:const f) {}) (for [[k w] (:coef f)] (lf* w (reduce lf-x one (map v (str/split k #",")))))))))))

(defn- broken [lp res name {:keys [rule node lhs rhs] z :zero}]   ;; nil when the row holds in this resource
  (try
    (let [sum (fn [ts] (reduce lf+ zero (map (fn [t] (term lp res name t)) ts)))
          bad (fn [m] (merge {:why :constraint :rule rule :node node :resource name} m))]
      (cond z (let [s (sum z)] (when-not (lf-zero? s) (bad {:rhs s})))
            (nil? rhs) (bad {})
            :else (let [l (term lp res name lhs) r (sum rhs)] (when-not (lf<= r l) (bad {:lhs l :rhs r})))))
    (catch :default e
      (if-let [s (::stop (ex-data e))] (merge {:rule rule :node node :resource name} s) (throw e)))))

;; ── what the result may keep (§2.4a): the tail rule ─────────────────────────────────────────────────────────────
;; an upper bound on the blocks of the call's own its result holds, nil when unknown: a constant, a parameter and a :recur hold none; a
;; let's local what its init holds (`sh`, name -> that), a loop's local `all`; an op its row's :kept and, when the row :holds them, what its
;; arguments hold; a callee its `cost callee … kept` form and what its arguments hold; anything else all the call allocated (`all`, its blocks
;; bound, nil when none), which also caps a sum past it
(defn- capped [s all] (if (and s all (not (lf<= s all))) all s))   ;; the result holds no more than the call allocated
(defn- kept [ctx sh all n]
  (let [[_ k a b c] n
        with (fn [own xs]
               (let [s (reduce (fn [acc x] (let [kx (kept ctx sh all x)] (when (and acc kx) (lf+ acc kx)))) own xs)]
                 (capped s all)))]
    (case k
      (:const :recur) zero
      :var (cond (contains? sh a) (get sh a) (contains? (:params ctx) a) zero :else all)
      :let (kept ctx (assoc sh a (kept ctx sh all b)) all c)
      :loop (kept ctx (into sh (map (fn [[nm]] [nm (if (contains? (:raws ctx) nm) zero all)]) a)) all b)   ;; a raw local holds nothing
      :if (let [ks (map (fn [m] (kept ctx sh all m)) (rest (arms ctx n)))] (when (every? some? ks) (reduce lf-max ks)))
      :op (let [r (axioms/row a b)]
            (cond (or (nil? r) (nil? (:kept r))) all
                  (:holds r) (with (lf (q (:kept r)) {}) (drop 4 n))
                  :else (lf (q (:kept r)) {})))
      :call (let [xs (drop 3 n) f (cond (= a (:self ctx)) nil (str/starts-with? a "@") {"kept" (lf (q (:kept (axioms/row "call/value" []))) {a [1 1]})} :else (get (:callees ctx) a))
                  vs (assoc (vals-of ctx sh xs (map (fn [j] (str "$" j)) (range (count xs)))) a (lf [0 1] {a [1 1]}))]   ;; a factor with no value: all
              (if (get f "kept") (with (try (term {} nil "kept" [:callee f vs]) (catch :default _ all)) xs) all))
      all)))

(defn- pure? [ctx ns]              ;; every op has a row, every callee a kept form: nothing else can hold a block
  (every? (fn [[_ k a b]] (case k :any false :op (some? (axioms/row a b))
                                  :call (or (= a (:self ctx)) (str/starts-with? a "@") (some? (get (get (:callees ctx) a) "kept"))) true))
          ns))

;; ── claims (§2.1) ───────────────────────────────────────────────────────────────────────────────────────────────
(defn- claim-fails [c ns rws lp res [k x :as claim]]   ;; nil when the certificate proves the claim, else why not
  (let [b (get (:bounds c) "blocks") b15 (get (:bounds c) "c15")
        no (fn [why] {:why :claim :claim claim :detail why})]
    (case k
      :no-alloc (when-not (and (lf-zero? b) (lf-zero? b15)) (no :exceeds))
      :alloc (when-not (and b (lf<= b x)) (no (if b :exceeds :no-bound)))
      :unboxed (when (some (fn [n] (and (= :op (second n)) (some #{"box"} (nth n 3)))) ns) (no :boxed))
      :balanced (when-not (:kept c) (no :no-kept))
      :sigma (let [s (get (:bounds c) "sigma")] (when-not (and s (lf<= s x)) (no (if s :exceeds :no-bound))))
      :sink-only                     ;; every op, call, closure and S-rule term outside the sink's subtree allocates nothing (σ is no allocation)
      (let [sink (some (fn [n] (when (= x (first n)) n)) ns)
            in (when sink (set (map first (tree-seq (fn [n] (seq (kids n))) kids sink))))
            ts (for [r rws :when (not (contains? in (:node r))) t (:rhs r) :when (contains? #{:ax :callee} (first t))] t)]
        (cond (or (nil? sink) (nil? b)) (no :no-bound)
              (every? (fn [t] (every? (fn [[name rs]] (or (= "sigma" name) (lf-zero? (term lp rs name t)))) res)) ts) nil
              :else (no :exceeds))))))

;; ── the domain (§2.8 (B)) ───────────────────────────────────────────────────────────────────────────────────────
;; `cost dom p kind` states parameter p's kind. Every op whose row reads its receiver's kind (:of) and whose receiver is of a known kind — p, a deref-atom of an atom kind
;; (atom/map -> map), a vector or map literal — is re-derived against it, a row for that kind alone (:dom) takes no other receiver, a reset-atom only a value of its content's kind,
;; a row's :key is the class of its keys (kc; operands :at, else the second); a callee with a stated domain (`cost callee … dom`), a self call and a recur keep the kinds by position;
;; a record constructor ("record", its type the first operand: kind record/<q>) passes each field `cost fields q …` names, and a get-record's key is one of them
(defn- kc [[_ k a _ _ [_ yk y] :as x]] (cond (and (= :const k) (integer? a) (<= -2147483648 a 2147483647)) :int (and (= :op k) (= "rem" a) (= 6 (count x)) (= :const yk) (integer? y) (not= 0 y) (<= -2147483648 y 2147483648)) :int (and (= :const k) (string? a)) :kw :else a))   ;; :int, 32 bits: a literal, a rem by one; :kw, a keyword's text
(defn- dom-fails [c ns [_ _ self ps body]]
  (let [own (into {} (keep-indexed (fn [j p] (when-let [kd (get (:dom c) p)] [(str "$" j) kd])) ps))
        of? (fn [y of] (and y (or (= y of) (str/starts-with? y (str of "/")))))]
    (concat (for [p (keys (:dom c)) :when (not (some #{p} ps))] {:why :dom :param p})
            (for [[i k a b x :as n] ns :let [r (when (= :op k) (axioms/row a b))] :when (or (and (:of r) (or (:dom r) (kind c x)) (not (of? (kind c x) (:of r)))) (and (= "reset-atom" a) (not= (kind c x) (str "atom/" (kind c (get n 5))))) (case (when (= :op k) a) "get-record" (not (some #{(get (get n 5) 2)} (get (:fields c) (kind c x)))) "record" (not= (count (get (:fields c) (kind c n))) (- (count n) 5)) false) (some (fn [p] (not= (:key r) (kc (get n (+ 4 p))))) (when (:key r) (:at r [1]))))]
              {:why :dom :node i :of (:of r)})
            (for [[i k a & xs] ns [j kd] (when (= :call k) (if (= a self) own (get (:cdom c) a)))
                  :when (not= kd (kind c (nth (vec xs) (parse-long (subs j 1)) nil)))] {:why :dom :node i :callee a})
            (for [r (recurs body) [j kd] own :when (not= kd (kind c (nth r (+ 2 (parse-long (subs j 1))) nil)))] {:why :dom :node (first r)}))))

;; ── the check ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn- check* [text]
  (let [c (parse text)
        ns (nodes (:cir c))
        [_ _ self ps body] (:cir c)
        ctx (facts {:params (set ps) :names ps :self self :bounds (:bounds c) :callees (:callees c) :dom (:dom c)} ns body)
        _ (when (not= (:axioms c) (axioms/axioms-id)) (stop :axioms {:named (:axioms c) :table (axioms/axioms-id)}))
        bounded? (nil? (:none c))
        res (filter (fn [[name _]] (some #{name} (:resources c))) resources)   ;; `blocks`, then `c15`, `sigma` or both
        _ (when (or (not (contains? #{["blocks"] ["blocks" "c15"] ["blocks" "sigma"] ["blocks" "c15" "sigma"]} (:resources c)))
                    (not (every? (set (:resources c)) (keys (:bounds c))))
                    (and (not bounded?)
                         (or (seq (:lp c)) (seq (:bounds c)) (not (some (fn [n] (= (second (:none c)) (first n))) ns)))))
            (stop :syntax {:detail :head}))
        rws (when bounded? (rows ctx #{} body))
        bad (concat
              (dom-fails (assoc c :ldom (into {} (for [[_ k a b] ns :let [y (when (= :let k) (kind c b))] :when y] [a y]))) ns (:cir c))
              (when bounded? (concat
                (for [[name rs] res n ns :when (nil? (get (:lp c) (str (:c rs) (first n))))]
                  {:why :missing-var :var (str (:c rs) (first n))})
                (for [[name rs] res r rws :let [x (broken (:lp c) rs name r)] :when x] x)
                (for [[name rs] res                                           ;; (6): the bound is C(1)
                      :let [b (get (:bounds c) name) c1 (get (:lp c) (str (:c rs) 1))]
                      :when (not (and b c1 (= b c1)))]
                  {:why :bound :resource name :bound b :lp c1}))))
        all (when bounded? (get (:bounds c) "blocks"))
        k (when (pure? ctx (tree-seq (fn [m] (seq (arms ctx m))) (fn [m] (arms ctx m)) body))                       ;; S8: a body that stores (a row's :stores) keeps all it allocates; and the result's own box (S6)
            (try (some-> (if (some (fn [[_ k a b]] (:stores (when (= :op k) (axioms/row a b)))) ns) all (kept ctx {} all body)) (lf+ (if (seq (:boxed ctx)) one zero)) (capped all)) (catch :default _ nil)))
        bad (concat bad
                    (when (and (:kept c) (not (and k (lf<= k (:kept c))))) [{:why :bound :resource "kept" :bound (:kept c) :lp k}])
                    (when (empty? bad) (keep (fn [cl] (claim-fails c ns rws (:lp c) res cl)) (:claims c))))]
    (if (seq bad)
      {:ok false :refused (vec bad)}
      (merge {:ok true :claims (:claims c) :kept (:kept c)}
             (if bounded? {:bound all :c15 (get (:bounds c) "c15") :sigma (get (:bounds c) "sigma")} {:none (:none c)})))))

(defn check
  "a certificate's verdict: {:ok true :bound lf :c15 lf-or-nil :kept lf-or-nil :sigma lf-or-nil :claims […]} (:c15 the
   class-15 bound in bytes, :sigma σ's, each nil when the certificate does not list it), for a `cost none` certificate {:ok true
   :none [reason node] :kept … :claims […]}, or {:ok false :refused [{:why w …} …]} with w one of :syntax :negative
   :overflow :axioms :cir-order :missing-var :constraint :bound :claim :dom"
  [text] (try (check* text)
       (catch :default e {:ok false :refused [(or (::stop (ex-data e)) {:why :syntax :detail (str e)})]})))
(defn check-record                             ;; the same over a record file's text: its `cost` lines; none: {:ok true :none :absent}
  [raw] (let [ls (filter (fn [l] (str/starts-with? l "cost ")) (str/split-lines raw))] (if (empty? ls) {:ok true :none :absent} (check (str/join "\n" ls)))))
(defn cert-of [v] (:vs.cost/cert (meta v)))    ;; a definition's certificate: its var's :vs.cost/cert metadata (§2.6)
