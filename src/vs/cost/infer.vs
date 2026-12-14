(ns vs.cost.infer
  "vs.cost.infer — cost inference (type-system unit 7, docs/type-system/U7-cost-certificates.md §2.1-2.6).

   From a definition's cost IR (CIR, §2.3) and the axiom table it generates the constraints of rules R1-R12 (§2.4),
   solves them, and writes the certificate (§2.6) that vs.cost.check re-checks by substitution. It also reads the
   claims a definition declares on its name (§2.1) and refuses a declared claim its certificate does not prove (§2.2).

   The fragment is AARA's linear, non-amortized one: a bound is a linear form over the sizes of the parameters, and a
   counted loop carries a constant potential an iteration. Its constraint graph has one cycle kind (a self call), so
   the least solution is one bottom-up pass: each node's cost is the sum or the maximum its rule names.

   Two resources are bounded, each with its own variables: `blocks` (classes 0-14: c.N for node N, p.N for the loop at
   N) and `c15` (class 15's bytes: b.N, q.N). A definition that has a blocks bound and no class-15 one — an axiom row
   it uses carries no :c15 — is certified for blocks alone (`resources=blocks`).

   Nothing here is trusted: the checker shares no code with this file, and a wrong certificate is refused there."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cost.axioms :as axioms]))

;; ── exact arithmetic: non-negative rationals [num den], lowest terms, parts at most 2^31 - 1 ────────────────────
(def ^:private cap 2147483647)

(defn- none! [reason node] (throw (ex-info (str "vs.cost.infer: no bound: " (name reason)) {::none [reason node]})))
(defn- gcd [a b] (if (vs.core/num-equals 0 b) a (recur b (vs.core/num-rem a b))))
(defn- rat [n d]
  (let [g (gcd n d) n (vs.core/num-quot n g) d (vs.core/num-quot d g)] (if (or (vs.core/num-gt n cap) (vs.core/num-gt d cap)) (none! :overflow 1) [n d])))
(defn- r+ [[a b] [c d]] (rat (vs.core/num-add (vs.core/num-mul a d) (vs.core/num-mul c b)) (vs.core/num-mul b d)))
(defn- r* [[a b] [c d]] (rat (vs.core/num-mul a c) (vs.core/num-mul b d)))
(defn- r<= [[a b] [c d]] (vs.core/num-le (vs.core/num-mul a d) (vs.core/num-mul c b)))
(defn- q [x] (cond (nil? x) [0 1] (integer? x) (rat x 1) :else (rat (first x) (second x))))

(defn- lf [c m] {:const c :coef (into {} (remove (fn [[_ v]] (= 0 (first v))) m))})
;; a value def is read alone in front of a program that requires this namespace (vs.main.compose/carried-data), so
;; it calls no fn of this file: MEASURED (pair P1 of ts/unit-7, 2026-12-14) `(lf [0 1] {})` here refused there
(def ^:private zero {:const [0 1] :coef {}})
(defn- lf+ [x y] (lf (r+ (:const x) (:const y)) (merge-with r+ (:coef x) (:coef y))))
(defn- lf* [r x] (lf (r* r (:const x)) (into {} (map (fn [[k v]] [k (r* r v)]) (:coef x)))))
(defn- lf<= [x y]
  (and (r<= (:const x) (:const y)) (every? (fn [[k v]] (r<= v (get (:coef y) k [0 1]))) (:coef x))))
(defn- lf-max [x y]
  (let [mx (fn [a b] (if (r<= a b) b a))] (lf (mx (:const x) (:const y)) (merge-with mx (:coef x) (:coef y)))))
(defn- lf-zero? [x] (and (some? x) (lf<= x zero)))

;; ── the text of a linear form (§2.6): the constant, then name:coefficient terms sorted by name ─────────────────
(defn- rat-text [[n d]] (if (= 1 d) (str n) (str n "/" d)))

(defn lf-text [x]
  (str/join " " (cons (rat-text (:const x))
                      (map (fn [k] (str k ":" (rat-text (get (:coef x) k)))) (sort (keys (:coef x)))))))

(defn- rat-of [s]
  (let [i (str/index-of s "/")]
    (if (nil? i) (rat (parse-long s) 1) (rat (parse-long (subs s 0 i)) (parse-long (subs s (inc i)))))))

(defn lf-of
  "a linear form's text -> the form. Its words by first and rest, no `[c & ts]`: in builder code (the pair's member code)
   a rest destructure calls vs.core/cons-cell, which the pair serves no row for. MEASURED (pair P3 of ts/unit-7,
   2026-12-14, `(i/lf-of \"3\")` from a program): RUN-TRIP vs.core/cons-cell"
  [s]
  (let [ws (str/split s #" ")]
    (lf (rat-of (first ws))
        (into {} (map (fn [t] (let [i (str/last-index-of t ":")] [(subs t 0 i) (rat-of (subs t (inc i)))])) (rest ws))))))

;; ── claims (§2.1) ───────────────────────────────────────────────────────────────────────────────────────────────
(defn- bad-claim [f] (throw (ex-info (str "vs.cost: a claim out of syntax: " (pr-str f)) {:vs.cost/claim-syntax {:form f}})))

(defn- claim-lf
  "a claim's linear form: n · k · (* k n) · (+ …) of those, k a non-negative integer or ratio, n a parameter's name"
  [f]
  (let [num (fn [k] (cond (and (integer? k) (vs.core/num-le 0 k) (vs.core/num-le k cap)) [k 1]
                          (and (number? k) (not (integer? k)))
                          (let [r (try [(vs.core/num-numerator k) (vs.core/num-denominator k)] (catch :default _ nil))]
                            (if (and r (vs.core/num-le 0 (first r)) (vs.core/num-le (first r) cap) (vs.core/num-le 1 (second r)) (vs.core/num-le (second r) cap)) r (bad-claim f)))
                          :else nil))]
    (cond (symbol? f) (lf [0 1] {(name f) [1 1]})
          (num f) (lf (num f) {})
          (and (seq? f) (= 3 (count f)) (= '* (first f)))
          (let [[_ a b] f]
            (cond (and (num a) (symbol? b)) (lf [0 1] {(name b) (num a)})
                  (and (num b) (symbol? a)) (lf [0 1] {(name a) (num b)})
                  :else (bad-claim f)))
          (and (seq? f) (= '+ (first f))) (reduce lf+ zero (map claim-lf (rest f)))
          :else (bad-claim f))))

;; claims, in top-level parts that take the claim map as an argument: no local closure over a map a `cond` chose.
;; MEASURED (pair P3 of ts/unit-7, 2026-12-14, from a program) on the one-let form those parts replace:
;; `(claims {:no-alloc true} nil)` answered [], `(claims :no-alloc nil)` answered [] once and threw "page … is not
;; resident and no tier serves it" once, and `(claims nil {:no-alloc true})` threw that each time — a read of a wrong
;; value, where a get on a parameter (lf-text's, on a program's map) answers right. The cause is not measured here (the
;; base's long-slot facts in a language namespace are C's suspect for the same class, 4:53 PM ET); this shape is the
;; one the measured reads have.
(defn- claim-map [meta-form dmeta]
  (cond (map? dmeta) dmeta
        (map? meta-form) meta-form
        (keyword? meta-form) (assoc {} meta-form true)
        :else {}))

(defn- claim-unq [f] (if (and (seq? f) (= 2 (count f)) (= 'quote (first f))) (second f) f))

(defn- claim-flag [m k]
  (let [v (get m k)] (cond (true? v) [[k]] (or (nil? v) (false? v)) nil :else (bad-claim {k v}))))

(defn- claim-bound [m k]
  (when (contains? m k)
    (let [f (claim-unq (get m k))]
      (if (and (seq? f) (= 2 (count f)) (= '<= (first f))) [[k (claim-lf (second f))]] (bad-claim {k f})))))

(defn- claims-of [m]
  (vec (concat (claim-flag m :no-alloc) (claim-bound m :alloc) (claim-flag m :sink-only) (claim-flag m :unboxed)
               (claim-flag m :balanced) (claim-bound m :sigma))))

(defn claims
  "the claims declared on a definition's name, from its metadata as written (meta-form: a keyword or a map, a bound
   still inside its quote) or as evaluated (dmeta), dmeta first: [[:no-alloc] [:alloc lf] [:sink-only] [:unboxed]
   [:balanced] [:sigma lf]], those present, in that order. Throws {:vs.cost/claim-syntax {:form f}}"
  [meta-form dmeta]
  (claims-of (claim-map meta-form dmeta)))

(defn holds?
  "true when a blocks bound (nil: none) satisfies the claim: :no-alloc a zero bound, [:alloc lf] a bound under lf term
   by term, :sink-only any bound. :unboxed and :balanced are not statements about the blocks bound (the checker proves
   them from the CIR and the kept line), so they hold here; a :sigma claim is a statement about the σ bound, never the
   blocks bound, so it holds of no blocks bound (`unproved` reads the σ bound)"
  [claim bound]
  (let [[k x] claim]
    (case k
      :no-alloc (lf-zero? bound)
      :alloc (and (some? bound) (lf<= bound x))
      :sink-only (some? bound)
      (:unboxed :balanced) true
      false)))

;; ── the CIR (§2.3) ──────────────────────────────────────────────────────────────────────────────────────────────
(defn- kids [n]
  (let [[_ k a b c] n]
    (case k
      :let [b c] :if [a b c] :op (drop 4 n) :call (drop 3 n) :recur (drop 2 n)
      :loop (concat (map (fn [p] (second p)) a) [b])
      nil)))

(defn- all-nodes [body] (tree-seq (fn [n] (seq (kids n))) kids body))

(defn- in?
  "is x an item of xs. Builder code reads this file (the analyzer's certificate hook, vs.analyzer/cost-def-cert), so its
   sets of names are vectors, and nothing here makes a set or calls one: a set literal of items is (hash-set …), whose
   vs.core/vs-hash-set calls conj-slab-arm, and the pair has no row for it. MEASURED (pair P2 of ts/unit-7, 2026-12-14):
   every certificate the analyzer asked for stopped `X 2 0 1217 vs.core/conj-slab-arm`. A set called as a function takes
   __vs-setGetArm, which is a trap stub in that pair too (read from its names, not run)"
  [xs x]
  (boolean (some (fn [y] (= x y)) xs)))

;; Builder code (this file is the pair's member code) passes no core fn as a value, conjes onto no nil, and intos onto a
;; vector only from a vector. MEASURED (pair P3 of ts/unit-7, 2026-12-14, from a program): `(i/constraints …)` and
;; `(i/solve …)` over a CIR of one var stopped RUN-TRIP vs.core/conj-slab-arm. A trip names no caller, so the site is
;; read, not measured: conj-slab-arm is served natively only for a vector onto a vector (jit_wasm.vs
;; w5-emit-conjslab-arm); every other shape takes the host leg u.d2, which the pair has no row for. conj as a value
;; (-c2-conj2) hands it a host array, and `(into v xs)` a lazy xs — the one-var CIR's only such site is constraints'
;; own `(into ["blocks"] (map …))`. So: a closure that calls conj by name (a direct `(conj v x)` is the u.f2 GROUND row,
;; program_runtime.vs accconj: a vector or a set, a trap on nil), and every lazy source put through `vec` (the u.f1
;; GROUND row vecof) before an into onto a vector.
(defn- conj-at
  "m with x conjed onto the vector at k (a fresh [] when k is absent)"
  [m k x]
  (assoc m k (conj (get m k []) x)))

(defn- all-distinct?
  "are the items of xs pairwise different (apply distinct? …, without distinct? as a value)"
  [xs]
  (let [v (vec xs) n (count v)]
    (loop [i 0 j 1]
      (cond (>= i n) true
            (>= j n) (recur (inc i) (+ i 2))
            (= (nth v i) (nth v j)) false
            :else (recur i (inc j))))))

(defn- scopes
  "[sh, sh+n1, sh+n1+n2, …]: (reductions conj sh names), without conj as a value"
  [sh names]
  (loop [out [sh] cur sh ns (seq names)]
    (if ns
      (let [nx (conj cur (first ns))] (recur (conj out nx) nx (next ns)))
      out)))

(defn- sized
  "|x| of an argument: a parameter's size, a non-negative integer constant's value; nil for anything else"
  [params sh [_ k a]]
  (cond (and (= :var k) (in? params a) (not (in? sh a))) (lf [0 1] {a [1 1]})
        (and (= :const k) (integer? a)) (if (> a cap) (none! :overflow 1) (lf [(if (< a 0) 0 a) 1] {}))
        :else nil))

(defn- recurs
  "the :recur nodes under n that belong to the loop n is the body of"
  [n]
  (filter (fn [m] (= :recur (second m))) (tree-seq (fn [m] (and (not= :loop (second m)) (seq (kids m)))) kids n)))

(defn- tails [nm n]
  (let [[_ k a b c] n]
    (case k
      :if (let [x (tails nm b) y (tails nm c)] (when (and x y) (concat x y)))
      :let (when (not= a nm) (tails nm c))
      [n])))

(defn- counted
  "[rule |t|] for a loop that counts a parameter up from a constant (R7) or walks a parameter's seq (R8), else nil"
  [params sh [_ _ binds body]]
  (let [[nm init] (first binds)
        [_ bk g x] body
        inner (into sh (vec (map first binds)))
        par (fn [sh [_ k a]] (when (and (= :var k) (in? params a) (not (in? sh a))) a))
        op? (fn [n o argc] (and (= :op (second n)) (= o (nth n 2)) (= (+ 4 argc) (count n))))
        me? (fn [[_ k a]] (and (= :var k) (= a nm)))
        steps? (fn [o]
                 (let [ts (tails nm x)]
                   (and ts (every? (fn [r] (and (some (fn [t] (= (first t) (first r))) ts)
                                                (< 2 (count r)) (op? (nth r 2) o 1) (me? (nth (nth r 2) 4))))
                                   (recurs body)))))]
    (when (and nm (= :if bk) (all-distinct? (map first binds)))
      (cond
        (and (= :const (second init)) (integer? (nth init 2)) (<= 0 (nth init 2))
             (op? g "<" 2) (me? (nth g 4)) (steps? "inc"))
        (let [t (nth g 5) k (when (op? t "quot" 2) (nth t 5))]
          (cond (par inner t) [:R7 (lf [0 1] {(par inner t) [1 1]})]
                (and k (par inner (nth t 4)) (= :const (second k)) (integer? (nth k 2)) (< 0 (nth k 2)) (<= (nth k 2) cap))
                [:R7 (lf [0 1] {(par inner (nth t 4)) (rat 1 (nth k 2))})]))
        (and (op? init "seq" 1) (par sh (nth init 4)) (me? g) (steps? "next"))
        [:R8 (lf [0 1] {(par sh (nth init 4)) [1 1]})]))))

;; ── constraints and their least solution, one pass ─────────────────────────────────────────────────────────────
;; A row is {:rule :node :lhs var :rhs [term …]}: lhs >= Σ rhs. A term is [:var v], a variable; [:lf form], a form
;; (an axiom's or a callee's cost at this call); [:mul p size], the potential p times a size. An R9 row carries :zero
;; instead: the terms that must sum to the zero form. The state is {:rows […] :sol {var form} :self [node …]}.
(def ^:private resources
  [{:name "blocks" :c "c." :p "p." :A :blocks :B :size}
   {:name "c15" :c "b." :p "q." :A :c15 :B :c15-size}
   {:name "sigma" :c "s." :p "r." :A :sigma :B :sigma-size}])

(defn- value [sol [k a b]]
  (case k
    :var (get sol a zero)
    :lf a
    :mul (lf* (:const (get sol a zero)) b)))

(defn- total [sol terms] (reduce lf+ zero (map (fn [t] (value sol t)) terms)))

(defn- raise [sol lhs rhs]
  (let [x (total sol rhs) o (get sol lhs)] (assoc sol lhs (if o (lf-max o x) x))))

(defn- add [st rule node lhs rhs]
  (assoc st :rows (conj (:rows st) {:rule rule :node node :lhs lhs :rhs (vec rhs)}) :sol (raise (:sol st) lhs rhs)))

(defn- weigh [node ws sizes]
  (reduce (fn [acc [w s]] (cond (= 0 (first w)) acc (nil? s) (none! :size node) :else (lf+ acc (lf* w s))))
          zero (map (fn [w s] [w s]) ws sizes)))

(defn- axiom [ctx node op reps sizes]
  (let [r (get (:axioms ctx) [op reps]) res (:res ctx)]
    (if (or (nil? r) (nil? (get r (:A res))))
      (none! :no-axiom node)
      (lf+ (lf (q (get r (:A res))) {}) (weigh node (map q (get r (:B res))) sizes)))))

(defn- callee [node f sizes]
  (let [names (map (fn [j] (str "$" j)) (range (count sizes)))]
    (when (or (nil? f) (not (every? (fn [nm] (in? names nm)) (keys (:coef f))))) (none! :callee node))
    (lf+ (lf (:const f) {}) (weigh node (map (fn [nm] (get (:coef f) nm [0 1])) names) sizes))))

;; ── what the runtime allocates for a call (§2.4b): S1-S6 ────────────────────────────────────────────────────────
(defn- results
  "the nodes whose value can be n's: through an if's branches, a let's body and a loop's exits; a recur is none"
  [n]
  (let [[_ k _ b c] n]
    (case k
      :if (concat (results b) (results c))
      :let (results c)
      :loop (results b)
      :recur []
      [n])))

(defn- scalar
  "what the table says an op answers: \"number\", \"boolean\", or nil for a heap value (or an op with no row)"
  [ctx op reps]
  (:answers (get (:axioms ctx) [op reps])))

(defn- raw-number?
  "may node n, a result of the definition, answer a number from raw flight (S6): a constant past the permanent boxes,
   a local nothing holds in a handle, an op that answers a number"
  [ctx [_ k a b]]
  (cond (= :const k) (and (integer? a) (or (< a -1024) (> a 65535)))
        (= :var k) (not (in? (:held ctx) a))
        (= :op k) (= "number" (scalar ctx a b))
        :else false))

(defn- heap-value?
  "may node n answer a heap value, which a closing scope keeps (S1): a local no op takes raw, an op that answers no
   scalar, a call of another definition, a closure, anything unknown; a self call is judged by the other results"
  [ctx [_ k a b]]
  (cond (or (= :const k) (= :recur k)) false
        (= :var k) (not (in? (:raws ctx) a))
        (= :op k) (nil? (scalar ctx a b))
        (= :call k) (not= a (:self ctx))
        :else true))

(defn- raw-result?
  "whether every value the definition answers is a number made in raw flight: an integer constant, an op whose row
   answers a number, a local all of whose sources are (a let's init; a loop's init and its recurs' args). A local bound
   to a parameter is not, even one some op takes raw (MEASURED, U7 §5 probes 14-15: a let of a parameter answers the
   parameter's own box; a loop counting from a parameter answers a fresh box at 100,000 and, past 2^31, the
   parameter's box, carried in a keep block). A self call answers what the others do. Then the definition answers raw,
   and the box its number is put in on the way back through a fn value is the call shape's, the harness's row
   (vs.cost.pin/call-shape; U7 §2.7, §7 Q10 ruling (ii)), which no rule charges. vs.cost.check's raw? is the same test"
  [ctx body]
  (let [add (fn [m [nm x]] (conj-at m nm x))
        ns (all-nodes body)
        src (reduce (fn [m [_ k a b]]
                      (case k
                        :let (add m [a b])
                        :loop (reduce add (reduce add m a)
                                      (mapcat (fn [r] (map (fn [[nm] x] [nm x]) a (drop 2 r))) (recurs b)))
                        m))
                    {} ns)
        fresh? (fn f [seen [_ k a b]]
                 (case k
                   :const (integer? a)
                   :op (= "number" (scalar ctx a b))
                   :var (or (in? seen a)
                            (and (contains? src a) (every? (fn [x] (f (conj seen a) x)) (get src a))))
                   false))
        ls (remove (fn [[_ k a]] (and (= :call k) (= a (:self ctx)))) (results body))]
    (boolean (and (seq ls) (every? (fn [n] (fresh? [] n)) ls)))))

(defn- with-facts
  "ctx with what S1-S6 read: :held (the parameters and every name an op takes as \"any\" or \"box\"), :raws (the names
   some op takes as \"raw\", less those held), :boxed (unless raw-result?, the results that may answer a raw number:
   S6, their box made in the body) and :heap"
  [ctx body]
  (let [ops (filter (fn [n] (= :op (second n))) (all-nodes body))
        named (fn [want] (vec (mapcat (fn [n] (keep (fn [[rep x]] (when (and (in? want rep) (= :var (second x))) (nth x 2)))
                                                    (map (fn [r x] [r x]) (nth n 3) (drop 4 n))))
                                      ops)))
        held (into (named ["any" "box"]) (:params ctx))
        c (assoc ctx :held held :raws (vec (remove (fn [nm] (in? held nm)) (named ["raw"]))))
        rs (results body)]
    (assoc c
           :boxed (if (raw-result? c body) [] (vec (map first (filter (fn [n] (raw-number? c n)) rs))))
           :heap (boolean (some (fn [n] (heap-value? c n)) rs)))))

(defn- scope-terms
  "the S-rule terms node n's rows carry, each [:lf form] at this resource: S6 a boxed result of a definition that does
   not answer raw (raw-result?); S1 a value a closing scope keeps (½ a keep block) — an op whose row :holds, a call (a self call only when the definition may answer a
   heap value), a loop that may answer one; S2 a loop's carry scope when a local is held; S3 a held local seeded by []
   or by a local, the analyzer's in-place builder; S4 a let of a fresh init (a :fresh op or any call); S5 a recur
   argument whose op :holds. And σ's (§3 step 9, U7 §7 Q1): every node `sigma/node`, the body's root `sigma/entry`"
  [ctx sh [i k a b :as n]]
  (let [ax (fn [op reps sizes] [:lf (axiom ctx i op reps sizes)])
        op-row (fn [x] (when (= :op (second x)) (get (:axioms ctx) [(nth x 2) (nth x 3)])))
        held? (fn [nm] (not (in? (:raws ctx) nm)))
        out (into (if (= 1 i) [(ax "sigma/node" [] []) (ax "sigma/entry" [] [])] [(ax "sigma/node" [] [])])
                  (if (in? (:boxed ctx) i) [(ax "scope/box" [] [])] []))]
    (into out
          (cond
            (= :op k) (if (:holds (get (:axioms ctx) [a b])) [(ax "scope/keep" [] [])] [])
            (= :call k) (if (or (not= a (:self ctx)) (:heap ctx)) [(ax "scope/keep" [] [])] [])
            (= :let k) (if (or (= :call (second b)) (:fresh (op-row b))) [(ax "scope/drop" [] [])] [])
            (= :recur k) (vec (keep (fn [x] (when (:holds (op-row x)) (ax "scope/supersede" [] []))) (drop 2 n)))
            (= :loop k)
            (vec (concat
              (if (some (fn [[nm]] (held? nm)) a) [(ax "scope/carry" [] [])] [])
              (keep (fn [[nm x]]
                      (when (held? nm)
                        (cond (= :var (second x)) (ax "scope/builder" ["any"] [(sized (:params ctx) sh x)])
                              (and (= :op (second x)) (= "vector" (nth x 2)) (= [] (nth x 3))) (ax "scope/builder" [] [])
                              :else nil)))
                    a)
              (if (some (fn [m] (heap-value? ctx m)) (results b)) [(ax "scope/keep" [] [])] [])))
            :else []))))

(defn- walk [ctx st sh n]
  (let [[i k a b c] n
        res (:res ctx)
        params (:params ctx)
        cv (fn [m] (str (:c res) (first m)))
        vars (fn [xs] (mapv (fn [x] [:var (cv x)]) xs))
        down (fn [st sh xs] (reduce (fn [st x] (walk ctx st sh x)) st xs))
        row (fn [st rule rhs] (add st rule i (cv n) (into (vec rhs) (scope-terms ctx sh n))))
        sizes (fn [xs] (map (fn [x] (sized params sh x)) xs))]
    (case k
      (:var :const) (row st :R1 [])                                                      ;; R1, S6, σ
      :any (none! :any i)                                                                 ;; R11
      :fn (row st :R10 [[:lf (axiom ctx i "fn" [] [])]])
      :let (row (walk ctx (walk ctx st sh b) (conj sh a) c) :R3 (vars [b c]))
      :if (let [st (down st sh [a b c])] (row (row st :R4 (vars [a b])) :R4 (vars [a c])))
      :recur (let [xs (drop 2 n)] (row (down st sh xs) :R6 (vars xs)))
      :op (let [xs (drop 4 n)]
            (row (down st sh xs) :R2 (into [[:lf (axiom ctx i a b (sizes xs))]] (vars xs))))
      :call (let [xs (drop 3 n)
                  st (down st sh xs)]
              (if (= a (:self ctx))                                                       ;; R12: solved at zero
                (row (conj-at st :self i) :R12 (into [[:lf zero]] (vars xs)))
                (row st :R5 (into [[:lf (callee i (get (get (:callees ctx) a) (:name res)) (sizes xs))]] (vars xs)))))
      :loop (let [names (map first a)
                  inits (map (fn [p] (second p)) a)
                  st (reduce (fn [st [x s]] (walk ctx st s x)) st (map (fn [x s] [x s]) inits (scopes sh names)))
                  st (walk ctx st (into sh (vec names)) b)
                  [_ bk g x y] b
                  t (counted params sh n)
                  [z e] (cond (not= :if bk) [[b] nil]
                              (empty? (recurs y)) [[g x] y]
                              (empty? (recurs x)) [[g y] x]
                              :else [[b] nil])]
              (if t
                (let [p (str (:p res) i)
                      st (add st (first t) i p (conj (vars [g x]) [:lf (axiom ctx i "sigma/node" [] [])]))]   ;; σ: a trip's own
                  (when (seq (:coef (get (:sol st) p))) (none! :loop i))                  ;; a potential is a constant
                  (row st (first t) (into [[:mul p (second t)]] (vars (concat [g y] inits)))))
                (do (when-not (lf-zero? (total (:sol st) (vars z))) (none! :loop i))      ;; R9, or no bound
                    (row (conj-at st :rows {:rule :R9 :node i :zero (vars z)})
                         :R9 (vars (concat (when e [e]) inits)))))))))

(defn- pass
  "one resource's constraints over the definition, solved: {:rows :sol :vars} or {:none reason :node n}"
  [res cir table callees]
  (let [[_ _ self ps body] cir]
    (try
      (let [st (walk (with-facts {:res res :params (vec ps) :self self :axioms table :callees callees} body)
                     {:rows [] :sol {} :self []} [] body)
            ns (all-nodes body)]
        (when (and (seq (:self st)) (not (lf-zero? (get (:sol st) (str (:c res) 1)))))
          (none! :recursion (first (:self st))))
        {:rows (:rows st)
         :vars (vec (concat (map (fn [n] (str (:c res) (first n))) ns)
                            (keep (fn [n] (let [p (str (:p res) (first n))] (when (contains? (:sol st) p) p))) ns)))})
      (catch :default e
        (if-let [x (::none (ex-data e))] {:none (first x) :node (second x)} (throw e))))))

(defn constraints
  "the linear program of a definition's CIR: {:resources [\"blocks\" …] :vars [\"c.1\" … \"p.1\" …] :rows [{:rule :R7
   :node 1 :lhs \"p.1\" :rhs […]} …]}, or {:none reason :node n} when the rules give no blocks bound — reason one of
   :any :recursion :no-axiom :loop :size :callee :overflow. `table` nil is vs.cost.axioms/rows; `callees` maps a
   callee's qualified name to {\"blocks\" lf \"c15\" lf \"sigma\" lf \"kept\" lf}, each over $0 $1 …, its parameters by
   position. c15 and sigma are each listed when their pass bounds them: a loop the rules do not count (R9) and a self
   call bound no σ, since a trip and a call each cost σ"
  [cir table callees]
   (let [table (or table axioms/rows)
         callees (or callees {})
         bl (pass (nth resources 0) cir table callees)
         more (when-not (:none bl)
                (keep (fn [res] (let [x (pass res cir table callees)] (when-not (:none x) (assoc x :name (:name res)))))
                      (rest resources)))]
     (if (:none bl)
       bl
       {:resources (into ["blocks"] (vec (map (fn [x] (:name x)) more)))
        :vars (into (:vars bl) (vec (mapcat (fn [x] (:vars x)) more))) :rows (into (:rows bl) (vec (mapcat (fn [x] (:rows x)) more)))})))

(defn solve
  "the least solution of a program `constraints` answered: {var form}"
  [lp]
  (reduce (fn [sol r] (if (:lhs r) (raise sol (:lhs r) (:rhs r)) sol))
          (zipmap (:vars lp) (repeat zero))
          (:rows lp)))

;; ── what the result may keep: the tail rule (§2.4a) ─────────────────────────────────────────────────────────────
(defn- capped [s all] (if (and s all (not (lf<= s all))) all s))   ;; the result holds no more than the call allocated

(defn- kept [ctx sh all n]
  (let [[_ k a b c] n
        with (fn [own xs]               ;; the result's own blocks and what its arguments hold, capped by `all`
               (let [s (reduce (fn [acc x] (let [kx (kept ctx sh all x)] (when (and acc kx) (lf+ acc kx)))) own xs)]
                 (capped s all)))]
    (case k
      (:const :recur) zero
      :var (cond (contains? sh a) (get sh a) (in? (:params ctx) a) zero :else all)
      :let (kept ctx (assoc sh a (kept ctx sh all b)) all c)
      :loop (kept ctx (into sh (vec (map (fn [[nm]] [nm (if (in? (:raws ctx) nm) zero all)]) a))) all b)   ;; a raw local holds nothing
      :if (let [x (kept ctx sh all b) y (kept ctx sh all c)] (when (and x y) (lf-max x y)))
      :op (let [r (get (:axioms ctx) [a b])]
            (cond (or (nil? r) (nil? (:kept r))) all
                  (:holds r) (with (lf (q (:kept r)) {}) (drop 4 n))
                  :else (lf (q (:kept r)) {})))
      :call (let [f (when (not= a (:self ctx)) (get (get (:callees ctx) a) "kept"))
                  xs (drop 3 n)]
              (if f
                (with (callee (first n) f (map (fn [x] (sized (:params ctx) sh x)) xs)) xs)
                all))
      all)))

(defn- pure? [ctx ns]
  (every? (fn [[_ k a b]]
            (case k
              :any false
              :op (some? (get (:axioms ctx) [a b]))
              :call (or (= a (:self ctx)) (some? (get (get (:callees ctx) a) "kept")))
              true))
          ns))

;; ── the certificate (§2.6) ──────────────────────────────────────────────────────────────────────────────────────
(defn- claim-text [[k x]]
  (case k
    (:alloc :sigma) (str "cost claim " (name k) " " (lf-text x))
    :sink-only (str "cost claim sink-only " x)
    (str "cost claim " (name k))))

(defn certificate
  "the certificate of a definition's CIR, as text: the lines of §2.6 joined by newlines. opts, a map ({} for none), each
   key optional: :axioms (a table; default vs.cost.axioms/rows), :callees (as `constraints` takes them), :claims
   (written as `cost claim` lines; whether they are PROVED is def-certificate!'s question and the checker's). One arity,
   as every function a program calls here: a program reaches this corpus namespace through the pair's rows, and a call
   of a function of two arities binds a trap there (MEASURED, pair P2 of ts/unit-7: `RUN-TRIP form 86
   vs.cost.infer/certificate`)"
  [cir opts]
   (let [table (or (:axioms opts) axioms/rows)
         callees (or (:callees opts) {})
         lp (constraints cir table callees)
         head (fn [rs] (str "cost v1 resources=" (str/join "," rs) " axioms="
                            (if (:axioms opts) (axioms/id-of table) (axioms/axioms-id))))
         cir-line (str "cost cir " (pr-str cir))
         claim-lines (map claim-text (:claims opts))]
     (str/join
       "\n"
       (if (:none lp)
         (concat [(head ["blocks"]) cir-line (str "cost none " (:none lp) " " (:node lp))] claim-lines)
         (let [sol (solve lp)
               [_ _ self ps body] cir
               ns (all-nodes body)
               ctx (with-facts {:params (vec ps) :self self :axioms table :callees callees} body)
               called (sort (distinct (keep (fn [[_ k a]] (when (and (= :call k) (not= a self)) a)) ns)))
               k (when (pure? ctx ns)            ;; and the result's own box (S6)
                   (try (some-> (kept ctx {} (get sol "c.1") body) (lf+ (if (seq (:boxed ctx)) (lf [1 1] {}) zero))
                                (capped (get sol "c.1")))
                        (catch :default _ nil)))]
           (concat [(head (:resources lp)) cir-line]
                   (for [f called r ["blocks" "c15" "sigma" "kept"] :let [x (get (get callees f) r)] :when x]
                     (str "cost callee " f " " r " " (lf-text x)))
                   (map (fn [v] (str "cost lp " v " " (lf-text (get sol v)))) (:vars lp))
                   [(str "cost bound blocks " (lf-text (get sol "c.1")))]
                   (when (in? (:resources lp) "c15") [(str "cost bound c15 " (lf-text (get sol "b.1")))])
                   (when (in? (:resources lp) "sigma") [(str "cost bound sigma " (lf-text (get sol "s.1")))])
                   (when k [(str "cost kept blocks " (lf-text k))])
                   claim-lines))))))

(defn- claim-of [s]
  (let [[k r] (str/split s #" " 2)]
    (cond (or (= "alloc" k) (= "sigma" k)) [(keyword k) (lf-of r)]
          (= "sink-only" k) [:sink-only (parse-long r)]
          :else [(keyword k)])))

(defn parse-certificate
  "a certificate's lines as data: {:resources […] :axioms id :cir :lp {\"c.1\" lf …} :bound lf :c15 lf :kept lf
   :callees {name {resource lf}} :claims […] :none [reason node]} — the keys its lines give"
  [text]
  (reduce
    (fn [c line]
      (let [[_ k r] (re-matches #"cost ([a-z0-9]+) (.+)" line)
            [a b d] (when r (str/split r #" " 3))
            after (fn [] (subs r (inc (count a))))]
        (case k
          "v1" (let [[_ rs ax] (re-matches #"resources=([a-z0-9,]+) axioms=(\S+)" r)]
                 (assoc c :resources (str/split rs #",") :axioms ax))
          "cir" (assoc c :cir (read-string r))
          "lp" (assoc-in c [:lp a] (lf-of (after)))
          "bound" (assoc c (if (= "blocks" a) :bound (keyword a)) (lf-of (after)))
          "kept" (assoc c :kept (lf-of (after)))
          "callee" (assoc-in c [:callees a b] (lf-of d))
          "claim" (conj-at c :claims (claim-of r))
          "none" (assoc c :none [(keyword (subs a 1)) (parse-long b)])
          c)))
    {:lp {} :callees {} :claims []}
    (remove str/blank? (str/split-lines text))))

(defn sig-of
  "a certificate as a callee's entry in `callees`: its bounds and kept form with each parameter renamed to its
   position ($0 $1 …), or nil for a certificate with no blocks bound"
  [text]
  (let [c (parse-certificate text)
        pos (zipmap (nth (:cir c) 3) (map (fn [j] (str "$" j)) (range)))
        by-pos (fn [x] (when x (lf (:const x) (into {} (map (fn [[k v]] [(get pos k) v]) (:coef x))))))]
    (when (:bound c)
      (into {} (remove (fn [[_ v]] (nil? v))
                       {"blocks" (by-pos (:bound c)) "c15" (by-pos (:c15 c)) "sigma" (by-pos (:sigma c)) "kept" (by-pos (:kept c))})))))

;; ── a declared claim is proved or refused (§2.2) ────────────────────────────────────────────────────────────────
(defn- unproved
  "nil when the certificate c proves the claim, else [why node]"
  [c [k x]]
  (let [b (:bound c)
        lost (fn [] (let [[r n] (:none c)] [(if (or (= :recursion r) (= :any r)) r :no-bound) n]))]
    (case k
      :sigma (cond (nil? b) (lost) (nil? (:sigma c)) [:no-bound 1] (not (lf<= (:sigma c) x)) [:exceeds 1])
      :unboxed (some (fn [n] (when (and (= :op (second n)) (in? (nth n 3) "box")) [:exceeds (first n)]))
                     (all-nodes (nth (:cir c) 4)))
      :balanced (when-not (:kept c) (if b [:no-bound 1] (lost)))
      :sink-only (cond (nil? x) [:no-bound 1] (nil? b) (lost) :else nil)   ;; the per-node proof is the checker's
      :no-alloc (cond (nil? b) (lost) (not (and (lf-zero? b) (lf-zero? (:c15 c)))) [:exceeds 1])
      :alloc (cond (nil? b) (lost) (not (lf<= b x)) [:exceeds 1]))))


;; ── cir-of: a definition's typed core -> its CIR (§2.3; step 5) ─────────────────────────────────────────────────
;; The typed core is the analyzer's data rendering of one analyzed single-arity definition with unit 1's slot facts
;; (vs.analyzer/cost-core-of), since unit 1 records no typed core of its own (§6). Its nodes:
;;   [:defn q [[slot name type] …] body]      the params; type: unit 1's slot text, or nil
;;   [:local slot name type]  [:lit kind value]  [:let [[slot name type init] …] body]  [:loop [[slot name type init] …] body]
;;   [:if t th el]  [:call "<fn var name>" [arg …]]  [:self [arg …]]  [:recur [arg …]]  [:vector [item …]]
;;   [:fn [captured-name …]]  [:other "<op>"]
;; The reps follow §2.3's rule: an argument is "raw" only in a position the rung consumes (a let or loop init, a recur
;; argument, an operand of a consumed op, an if test, an arm of a consumed if, a loop's exit); an op in value position
;; (the result outside a loop, a call's argument, a collection item) takes "box". A receiver-dispatching op (conj, count)
;; is written only on a receiver unit 1 types as a vector (or a node that makes one), else :any (§2.10 row 5).

(def ^:private num-ops
  {"vs.core/num-add" "+" "vs.core/num-sub" "-" "vs.core/num-mul" "*" "vs.core/num-inc" "inc" "vs.core/num-dec" "dec"
   "vs.core/num-quot" "quot" "vs.core/num-rem" "rem" "vs.core/num-lt" "<" "vs.core/num-lte" "<=" "vs.core/num-gt" ">"
   "vs.core/num-gte" ">=" "vs.core/num-band" "bit-and" "vs.core/num-bor" "bit-or" "vs.core/num-bxor" "bit-xor"})

(defn- vec-type? [t] (and (string? t) (or (str/starts-with? t "[:vec ") (str/starts-with? t "[:tuple"))))
(defn- num-type? [t] (or (= ":long" t) (= ":double" t)))
(defn- non-num-type? [t] (and (string? t) (not (num-type? t)) (not (str/starts-with? t "t")) (not (str/starts-with? t "[:any"))))

(defn- cir-walk
  "[cir-node next-index] for core node n at index i; raw?: the position is consumed; env: slot -> {:name :type :raw}"
  [st env n i raw?]
  (let [k (first n)
        leaf (fn [x] [x (inc i)])
        args (fn [xs j raw2?] (reduce (fn [[out j] x] (let [[c j2] (cir-walk st env x j raw2?)] [(conj out c) j2])) [[] j] xs))
        vecish? (fn [x] (case (first x)
                          :local (vec-type? (:type (get env (second x))))
                          :vector (empty? (second x))
                          :call (or (= (second x) "conj") (= (second x) (subs "vs.core/rt-supersede " 0 20)))
                          false))
        rep-of (fn [x] (case (first x)
                         :local (let [e (get env (second x))]
                                  (cond (non-num-type? (:type e)) "any" (:raw e) "raw" (num-type? (:type e)) "box" :else "any"))
                         :lit (if (= "int" (second x)) "box" "any")
                         :call (if (contains? num-ops (second x)) "box" "any")
                         "any"))]
    (case k
      :local (let [e (get env (second n))] (leaf [i :var (:name e)]))
      :lit (leaf [i :const (cond (= "int" (second n)) (nth n 2) (= "null" (second n)) nil :else :other)])
      :let (let [bs (second n)]
             (if (empty? bs)
               (cir-walk st env (nth n 2) i raw?)
               (let [[slot nm ty init] (first bs)
                     [ci j] (cir-walk st env init (inc i) true)
                     raw (or (= :op (second ci)) (and (= :const (second ci)) (integer? (nth ci 2)))
                             (and (= :var (second ci)) (:raw (some (fn [[_ e]] (when (= (:name e) (nth ci 2)) e)) env))))
                     env2 (assoc env slot {:name (get @st slot) :type ty :raw (and raw (not (non-num-type? ty)))})
                     [cb j2] (cir-walk st env2 [:let (vec (rest bs)) (nth n 2)] j raw?)]
                 [[i :let (get @st slot) ci cb] j2])))
      :loop (let [[pairs env2 j] (reduce (fn [[ps e j] [slot nm ty init]]
                                           (let [[ci j2] (cir-walk st e init j true)
                                                 raw (or (= :op (second ci)) (and (= :const (second ci)) (integer? (nth ci 2))))]
                                             [(conj ps [(get @st slot) ci]) (assoc e slot {:name (get @st slot) :type ty :raw (and raw (not (non-num-type? ty)))}) j2]))
                                         [[] env (inc i)] (second n))
                  [cb j2] (cir-walk st env2 (nth n 2) j true)]
              [[i :loop pairs cb] j2])
      :if (let [[ct j] (cir-walk st env (nth n 1) (inc i) true)
                [c1 j2] (cir-walk st env (nth n 2) j raw?)
                [c2 j3] (cir-walk st env (nth n 3) j2 raw?)]
            [[i :if ct c1 c2] j3])
      :recur (let [[cs j] (args (second n) (inc i) true)] [(into [i :recur] cs) j])
      :self (let [[cs j] (args (second n) (inc i) false)] [(into [i :call (::self-name @st)] cs) j])
      :vector (if (empty? (second n)) (leaf [i :op "vector" []]) (leaf [i :any "vector-items"]))
      :fn (leaf [i :fn (vec (second n))])
      :other (leaf [i :any (str "op " (second n))])
      :call (let [f (second n) xs (nth n 2) op (get num-ops f)]
              ;; never the bare "vs.core/rt-supersede": an override row's name as a constant keys its closure row in the
              ;; core's link (analyzer.vs ty-redef-name's note, base 697bfb3208f)
              (cond
                (= f (subs "vs.core/rt-supersede " 0 20)) (if (= 2 (count xs)) (cir-walk st env (second xs) i raw?) (leaf [i :any "supersede"]))
                (some? op)
                (if (some (fn [x] (and (= :local (first x)) (non-num-type? (:type (get env (second x)))))) xs)
                  (leaf [i :any (str "op " op " on a non-number")])
                  (let [[cs j] (args xs (inc i) raw?)]
                    [(into [i :op op (vec (repeat (count xs) (if raw? "raw" "box")))] cs) j]))
                (and (= f "conj") (= 2 (count xs)))
                (if (vecish? (first xs))
                  (let [[cs j] (args xs (inc i) false)] [(into [i :op "conj" ["any" (rep-of (second xs))]] cs) j])
                  (leaf [i :any "conj-receiver"]))
                (and (= f "vs.core/char-count") (= 1 (count xs)))
                (if (vecish? (first xs))
                  (let [[cs j] (args xs (inc i) false)] [(into [i :op "count" ["any"]] cs) j])
                  (leaf [i :any "count-receiver"]))
                (and (str/includes? f "/") (not (str/starts-with? f "vs.core/")) (not (str/starts-with? f "clojure.core/")))
                (let [[cs j] (args xs (inc i) false)] [(into [i :call f] cs) j])
                :else (leaf [i :any (str "no-axiom " f)])))
      (leaf [i :any (str "core " k)]))))

(defn cir-of
  "the CIR (§2.3) of a typed core (above), its binders renamed apart: a name bound twice gets a '<k> suffix"
  [core]
  (let [[_ q params body] core
        binders (fn binders [n] (concat (when (or (= :let (first n)) (= :loop (first n))) (map (fn [[s nm]] [s nm]) (second n)))
                                       (when (vector? n) (mapcat (fn [x] (when (vector? x) (if (keyword? (first x)) (binders x) (mapcat binders (filter (fn [y] (vector? y)) x))))) (rest n)))))
        names (reduce (fn [[m seen] [s nm]]
                        (if (contains? m s) [m seen]
                            (let [k (get seen nm 0)] [(assoc m s (if (= 0 k) nm (str nm "'" k))) (assoc seen nm (inc k))])))
                      [{} {}] (concat (map (fn [[s nm]] [s nm]) params) (binders body)))
        st (atom (assoc (first names) ::self-name q))
        env (into {} (map (fn [[s nm ty]] [s {:name (get @st s) :type ty :raw false}]) params))
        [cb _] (cir-walk st env body 1 true)]   ;; the result position is consumed: the caller takes it raw where its rep is (§2.10 row 22)
    [0 :defn q (mapv (fn [[s]] (get @st s)) params) cb]))

(defn def-certificate!
  "the certificate of the definition `qualified` (its CIR, the claims its name declares, its callees' bounds).
   A definition with no claim is never refused: with no bound it gets a `cost none` certificate. A declared claim
   the certificate does not prove throws {:vs.cost/refused {:def q :claim c :why w :node n}}, w one of :no-bound
   :exceeds :recursion :any, c the claim's keyword (a claim with a form: [keyword form])"
  [qualified cir claims callee-sigs]
  (let [text (certificate cir {:callees callee-sigs :claims claims})
        c (parse-certificate text)]
    (doseq [cl claims]
      (when-let [[w n] (unproved c cl)]
        (throw (ex-info (str "vs.cost: " qualified " does not prove its claim " (name (first cl)) ": " (name w))
                        {:vs.cost/refused {:def qualified :claim (if (= 1 (count cl)) (first cl) cl) :why w :node n}}))))
    text))

;; ── the analyzer's entry (§2.2): vs.analyzer/cost-def-cert calls this for a definition whose name, defn meta form
;; or ns attr map carries a cost key; the texts are those metadata FORMS as written (unevaluated, a bound still quoted)
(def ^:private session-sigs (atom {}))   ;; qualified -> its sig-of: the callees of the session's later definitions
(defn- meta-map [f]   ;; a metadata form as read: a map, a keyword, or a defn's (clojure.core/merge m …) of maps
  (cond (map? f) f
        (keyword? f) {f true}
        (seq? f) (reduce (fn [a x] (if (map? x) (merge a x) a)) {} (rest f))
        :else {}))
(defn analyzer-certificate
  "the certificate of a definition the analyzer is compiling (core: its typed core, nil for a shape cir-of does not
   take), or nil when it declares no claim and its ns does not ask for certificates; throws the refusal (§2.2)"
  [qualified core name-meta-text defn-meta-text ns-meta-text]
  (let [rd (fn [t] (when t (read-string t)))
        nm (meta-map (rd ns-meta-text))
        ns-claims (into {} (map (fn [k] [k true]) (filter (fn [k] (keyword? k)) (get nm :vs.cost/claims))))
        m (merge ns-claims (meta-map (rd name-meta-text)) (meta-map (rd defn-meta-text)))
        cls (claims nil m)]
    (when (or (seq cls) (true? (get nm :vs.cost/certs)))
      (let [cir (if core (cir-of core) [0 :defn qualified [] [1 :any "no typed core"]])
            text (def-certificate! qualified cir cls @session-sigs)
            sg (sig-of text)]
        (when sg (swap! session-sigs (fn [m] (assoc m qualified sg))))
        text))))

(defn record-certificate
  "§3 step 6: the certificate a record carries — every definition the minting session compiles, claimed or not, with
   no claim lines (a record's claims are its source's, read by gate 22 from the `cost claim` lines a claimed definition
   writes). Never throws: a definition the inference cannot take answers nil, writes no `cost` line, and gate 22 names
   its record"
  [qualified core]
  (try
    (let [cir (if core (cir-of core) [0 :defn qualified [] [1 :any "no typed core"]])
          text (def-certificate! qualified cir [] @session-sigs)
          sg (sig-of text)]
      (when sg (swap! session-sigs (fn [m] (assoc m qualified sg))))
      text)
    (catch Throwable e nil)))

(defn cert-rows
  "§3 step 6: a certificate's text -> the minting session's dump rows, `<qualified> <cost line>`, in the certificate's
   own line order (records.vs reads them back by their `cost ` prefix)"
  [qualified text]
  (mapv (fn [l] (str qualified " " l)) (str/split-lines text)))

(defn sigma-bound?
  "§3 step 9: true when a certificate's text bounds σ (it has a `cost bound sigma` line), so its definition's module
   is metered where it is emitted (vs.analyzer/cost-sigma-note!, vs.jit-wasm/def-meter!)"
  [text]
  (let [ls (str/split-lines text)]
    (loop [i 0] (cond (>= i (count ls)) false
                      (str/starts-with? (nth ls i) "cost bound sigma ") true
                      :else (recur (+ i 1))))))

