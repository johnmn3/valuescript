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
  (:require [vs.cost.axioms :as axioms]))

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

;; ── the builder kit: how this file walks a collection ─────────────────────────────────────────────────────────────
;; This file is member code: vs.analyzer/cost-def-cert calls it in every compile, so the pair carries it, and THE
;; LINK's pair rules bind each bare core name it calls to what the pair serves under that name — a kernel GROUND row
;; (count conj str = subs vec second …), the program family's prog-- member (reduce map filter sort …), or core's VSv1
;; vs- member, whose bodies reach host stubs the pair has no row for. MEASURED on pair P4 of ts/unit-7 (2026-12-14
;; ~6:20 PM ET, each call alone in a program, `VALUESCRIPT_PATH=<P4> VS_SOURCEMAP=0 bin/vs run`): vs-rest, vs-seq,
;; vs-next, vs-cons and vs-every? over a vector stop `RUN-TRIP vs.core/cons-cell`; vs-seq and vs-rest over a lazy
;; seq `vs.core/seq-chain`; vs-empty? `vs.core/is-empty`; vs-conj onto a vector, a set or nil
;; `vs.core/conj-slab-arm`; vs-get and vs-nth are not in the pair (each trips on its own name); vs-merge of {:a 1} and
;; {:b 2} answers {}. vs-first, vs-count, vs-str, vs-keys, vs-merge-with, vs-apply, vs-contains?, vs-pop and
;; vs-assoc-in answer right.
;; Those are base defects (C's, U7 §3); here every walk is a reduce into a vector with a direct conj (the GROUND row
;; accconj), count and nth over a vector, get and assoc on a map, loop/recur, and no core fn is passed as a value.
;; A lazy seq never reaches a core fn: the kit answers vectors.
(defn- v-of "the items of a reducible coll (vector, list, a map's entries, a seq; nil: none) as a vector" [c]
  (reduce (fn [acc x] (conj acc x)) [] c))
(defn- v-from "the items of vector v from index k on" [v k]
  (let [n (count v)] (loop [i k out []] (if (< i n) (recur (inc i) (conj out (nth v i))) out))))
(defn- v-take "the first k items of vector v" [v k]
  (loop [i 0 out []] (if (< i k) (recur (inc i) (conj out (nth v i))) out)))
(defn- v-map [f c] (reduce (fn [acc x] (conj acc (f x))) [] c))
(defn- v-map2 "(map f a b) over two vectors, to the shorter" [f a b]
  (let [n (if (< (count a) (count b)) (count a) (count b))]
    (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out (f (nth a i) (nth b i)))) out))))
(defn- v-filter [f c] (reduce (fn [acc x] (if (f x) (conj acc x) acc)) [] c))
(defn- v-remove [f c] (reduce (fn [acc x] (if (f x) acc (conj acc x))) [] c))
(defn- v-keep [f c] (reduce (fn [acc x] (let [y (f x)] (if (nil? y) acc (conj acc y)))) [] c))
(defn- v-cat [a b] (reduce (fn [acc x] (conj acc x)) (v-of a) b))
(defn- v-mapcat [f c] (reduce (fn [acc x] (reduce (fn [a2 y] (conj a2 y)) acc (f x))) [] c))
(defn- v-some "the first truthy (f x) over c, else nil" [f c] (reduce (fn [hit x] (if hit hit (f x))) nil c))
(defn- v-every? [f c] (reduce (fn [ok x] (if ok (if (f x) true false) false)) true c))
(defn- v-range
  "[0 1 … n-1], each the numeric tower's (vs.core/num-add by name): the items escape, and a language namespace's raw
   `+` escapes as a float box (C, mailbox 3:56 and 5:50 PM ET 2026-12-14)"
  [n]
  (loop [i 0 out []] (if (< i n) (recur (vs.core/num-add i 1) (conj out i)) out)))
(defn- v-fill "n copies of x" [n x] (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out x)) out)))
(defn- v-distinct [c] (reduce (fn [acc x] (if (v-some (fn [y] (= x y)) acc) acc (conj acc x))) [] c))
(defn- m-of "a map from [k v] pairs, in order" [ps] (reduce (fn [m [k v]] (assoc m k v)) {} ps))
(defn- m-keys [m] (reduce (fn [acc [k _]] (conj acc k)) [] m))
(defn- m-has? [m k] (not= ::absent (get m k ::absent)))
(defn- m-merge "b's entries over a's" [a b] (reduce (fn [m [k v]] (assoc m k v)) (if (nil? a) {} a) b))
(defn- m-merge-with [f a b] (reduce (fn [m [k v]] (assoc m k (if (m-has? m k) (f (get m k) v) v))) (if (nil? a) {} a) b))
(defn- v-join "the items' str, sep between" [sep c]
  (let [v (v-of c) n (count v)]
    (loop [i 0 s ""] (if (< i n) (recur (inc i) (if (= 0 i) (str (nth v i)) (str s sep (nth v i)))) s))))
;; strings by subs and count (GROUND rows): no regex, no clojure.string
(defn- s-index "the index of the one-character string ch in s at or after from, or nil" [s ch from]
  (let [n (count s)] (loop [i from] (cond (>= i n) nil (= ch (subs s i (inc i))) i :else (recur (inc i))))))
(defn- s-last-index [s ch] (loop [i (dec (count s))] (cond (< i 0) nil (= ch (subs s i (inc i))) i :else (recur (dec i)))))
(defn- s-starts? [s p] (and (<= (count p) (count s)) (= p (subs s 0 (count p)))))
(defn- s-ends? [s p] (and (string? s) (<= (count p) (count s)) (= p (subs s (- (count s) (count p))))))
(defn- s-find "the index of text p in s, or nil" [s p]
  (let [n (count s) m (count p)] (loop [i 0] (cond (> (+ i m) n) nil (= p (subs s i (+ i m))) i :else (recur (inc i))))))
(defn- s-split
  "s cut at each one-character ch, as clojure.string/split cuts at a one-character pattern: at most `limit` parts
   when limit > 0; limit 0, every part, trailing empty parts dropped; no ch in s, [s]"
  [s ch limit]
  (if (nil? (s-index s ch 0))
    [s]
    (let [n (count s)
          parts (loop [i 0 start 0 out []]
                  (cond (and (< 0 limit) (= (count out) (dec limit))) (conj out (subs s start))
                        (>= i n) (conj out (subs s start))
                        (= ch (subs s i (inc i))) (recur (inc i) (inc i) (conj out (subs s start i)))
                        :else (recur (inc i) start out)))]
      (if (< 0 limit)
        parts
        (v-take parts (loop [k (count parts)] (if (and (< 0 k) (= "" (nth parts (dec k)))) (recur (dec k)) k)))))))
(defn- s-blank? [s]
  (let [n (count s)] (loop [i 0] (cond (>= i n) true (s-index " \t\r\n" (subs s i (inc i)) 0) (recur (inc i)) :else false))))
(defn- s-code
  "the code of s's character at i: vs.core/char-code-at-0 of a local, which the emitter answers inline for an ASCII
   lead byte (backend.vs d-emit-charcode0) and else calls by name, the u.f1 GROUND row cc0"
  [s i]
  (let [c (subs s i (inc i))] (vs.core/char-code-at-0 c)))
(defn- s-before?
  "does string a sort before string b, as compare orders strings: code by code, a prefix first. Not compare by name:
   the pair's bare sort is prog--sort, a lazy seq (core.vs prog--sort--1), and core's seq of a lazy seq trips
   seq-chain (MEASURED, pair P4 of ts/unit-7, 2026-12-14, from a program: `(vs.core/vs-seq (map (fn [x] x) [1 2]))`
   RUN-TRIP vs.core/seq-chain; that member code reducing prog--sort's answer reaches it is read, not run)"
  [a b]
  (let [na (count a) nb (count b)]
    (loop [i 0]
      (cond (>= i na) (< na nb)
            (>= i nb) false
            :else (let [x (s-code a i) y (s-code b i)] (cond (< x y) true (< y x) false :else (recur (inc i))))))))
(defn- v-sort-by
  "c's items as a vector ordered by (kf x) under s-before?, stable (sort-by's order: equal keys keep c's order)"
  [kf c]
  (reduce (fn [acc x]
            (let [kx (kf x) n (count acc)
                  j (loop [j 0] (cond (>= j n) n (s-before? kx (kf (nth acc j))) j :else (recur (inc j))))]
              (v-cat (conj (v-take acc j) x) (v-from acc j))))
          [] c))
(defn- v-sort "strings c, sorted" [c] (v-sort-by (fn [x] x) c))
(defn- s-long
  "parse-long of decimal digits with an optional leading -, else nil. The value is the numeric tower's (vs.core/num-*
   by name, as rat's): it escapes into the certificate's rationals"
  [s]
  (let [n (count s) neg (and (< 0 n) (= "-" (subs s 0 1))) i0 (if neg 1 0)]
    (if (>= i0 n)
      nil
      (loop [i i0 acc 0]
        (if (< i n)
          (let [c (s-code s i)]
            (if (and (<= 48 c) (<= c 57))
              (recur (inc i) (vs.core/num-add (vs.core/num-mul acc 10) (vs.core/num-sub c 48)))
              nil))
          (if neg (vs.core/num-sub 0 acc) acc))))))

(defn- lf [c m] {:const c :coef (m-of (v-remove (fn [[_ v]] (= 0 (first v))) m))})
;; a value def is read alone in front of a program that requires this namespace (vs.main.compose/carried-data), so
;; it calls no fn of this file: MEASURED (pair P1 of ts/unit-7, 2026-12-14) `(lf [0 1] {})` here refused there
(def ^:private zero {:const [0 1] :coef {}})
(defn- lf+ [x y] (lf (r+ (:const x) (:const y)) (m-merge-with (fn [a b] (r+ a b)) (:coef x) (:coef y))))
(defn- lf* [r x] (lf (r* r (:const x)) (m-of (v-map (fn [[k v]] [k (r* r v)]) (:coef x)))))
(defn- lf<= [x y]
  (and (r<= (:const x) (:const y)) (v-every? (fn [[k v]] (r<= v (get (:coef y) k [0 1]))) (:coef x))))
(defn- lf-max [x y]
  (let [mx (fn [a b] (if (r<= a b) b a))] (lf (mx (:const x) (:const y)) (m-merge-with mx (:coef x) (:coef y)))))
(defn- lf-zero? [x] (and (some? x) (lf<= x zero)))
;; A PRODUCT OF SIZES (U7 §2.8, the walks unit): a counted loop whose trip costs a form over sizes the loop does not
;; bind (its potential, R7 and R8) costs that form times its count, so a term's name may be a monomial, its factors the
;; parameters' names sorted and joined by a comma, which no name holds (the reader reads it as whitespace): |l|·|n| is
;; "l,n". vs.cost.check multiplies the same way (lf-x), and vs.cost.pin/bound-at reads a monomial as the product
(defn- mono [a b] (v-join "," (v-sort (v-cat (s-split a "," 0) (s-split b "," 0)))))
(defn- lf-x "x times y" [x y]
  (reduce (fn [acc [k r]] (lf+ acc (lf [0 1] (m-of (v-cat [[k (r* r (:const y))]]
                                                          (v-map (fn [[j t]] [(mono k j) (r* r t)]) (v-of (:coef y))))))))
          (lf* (:const x) y) (v-of (:coef x))))

;; ── the text of a linear form (§2.6): the constant, then name:coefficient terms sorted by name ─────────────────
(defn- rat-text [[n d]] (if (= 1 d) (str n) (str n "/" d)))

(defn lf-text [x]
  (v-join " " (v-cat [(rat-text (:const x))]
                     (v-map (fn [k] (str k ":" (rat-text (get (:coef x) k)))) (v-sort (m-keys (:coef x)))))))

(defn- rat-of [s]
  (let [i (s-index s "/" 0)]
    (if (nil? i) (rat (s-long s) 1) (rat (s-long (subs s 0 i)) (s-long (subs s (inc i)))))))

(defn lf-of
  "a linear form's text -> the form. Its words by index, the kit's (MEASURED, pair P3 of ts/unit-7, 2026-12-14,
   `(i/lf-of \"3\")` from a program, when they were (rest ws): RUN-TRIP vs.core/cons-cell)"
  [s]
  (let [ws (s-split s " " 0)]
    (lf (rat-of (nth ws 0))
        (m-of (v-map (fn [t] (let [i (s-last-index t ":")] [(subs t 0 i) (rat-of (subs t (inc i)))])) (v-from ws 1))))))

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
          (and (seq? f) (= 3 (count (v-of f))) (= '* (nth (v-of f) 0)))
          (let [[_ a b] (v-of f)]
            (cond (and (num a) (symbol? b)) (lf [0 1] {(name b) (num a)})
                  (and (num b) (symbol? a)) (lf [0 1] {(name a) (num b)})
                  :else (bad-claim f)))
          (and (seq? f) (< 0 (count (v-of f))) (= '+ (nth (v-of f) 0)))
          (reduce (fn [acc x] (lf+ acc (claim-lf x))) zero (v-from (v-of f) 1))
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

(defn- claim-unq [f] (if (and (seq? f) (= 2 (count (v-of f))) (= 'quote (nth (v-of f) 0))) (nth (v-of f) 1) f))

(defn- claim-flag [m k]
  (let [v (get m k)] (cond (true? v) [[k]] (or (nil? v) (false? v)) nil :else (bad-claim {k v}))))

(defn- claim-bound [m k]
  (when (m-has? m k)
    (let [f (claim-unq (get m k))]
      (if (and (seq? f) (= 2 (count (v-of f))) (= '<= (nth (v-of f) 0))) [[k (claim-lf (nth (v-of f) 1))]] (bad-claim {k f})))))

(defn- claims-of [m]
  (reduce (fn [acc x] (v-cat acc x)) []
          [(claim-flag m :no-alloc) (claim-bound m :alloc) (claim-flag m :sink-only) (claim-flag m :unboxed)
           (claim-flag m :balanced) (claim-bound m :sigma)]))

(defn claims
  "the claims declared on a definition's name, from its metadata as written (meta-form: a keyword or a map, a bound
   still inside its quote) or as evaluated (dmeta), dmeta first: [[:no-alloc] [:alloc lf] [:sink-only] [:unboxed]
   [:balanced] [:sigma lf]], those present, in that order. Throws {:vs.cost/claim-syntax {:form f}}"
  [meta-form dmeta]
  (claims-of (claim-map meta-form dmeta)))

;; ── the domain (U7 §2.8 (B); the coordinator's conditions, 2026-12-16 6:47 PM ET) ────────────────────────────────
;; A claim holds for EVERY argument unless the definition states a domain: `^{:balanced true :vs.cost/dom '{m :map}}`
;; reads "balanced for m a map". A kind is a receiver test the axiom rows' :of names (vs.cost.axioms); the domain is
;; stated, never inferred, and the certificate carries it as `cost dom <param> <kind>` lines, so its claims are proved
;; for that domain alone and the checker re-derives every :of op on a domain parameter against it (vs.cost.check)
(def ^:private dom-kinds ["map" "vector" "text" "list" "longs" "atom/map" "atom/vector"])
;; THE RECORD TYPES (U7 §2.8 (B), the record unit; C, 2026-12-16 11:23 PM ET: "the domain names the record's type, whose
;; fields the checker can read"): a defrecord's qualified name -> its fields' keyword texts [":a" ":b"], noted by the
;; analyzer (vs-deftype, cost-note-record!) for a record the view serves whose fields carry no hint, so each is a ref
;; field of its struct (sstruct.vs type 4). A domain names one as :record/R ("record/<ns>/R": a RECORD struct of R's
;; shape, as its constructor (R. …) makes it, never the map an assoc of another key makes, core.vs:18321) or
;; :atom-record/R (an atom holding one, "atom/record/<ns>/R": one slash in the keyword, which tools.reader requires); a
;; certificate carries its fields as a `cost fields <q> :a :b` line
(def ^:private record-types (atom {}))
(defn note-record-type! [q fields] (swap! record-types (fn [m] (assoc m q fields))) nil)
;; THE MULTIMETHODS (U7 §2.8, THE MULTIMETHOD CALL): a defmulti's qualified name -> {:kw [n text], its READER KEYWORD's
;; printed length in bytes and text (macros.vs -mm-reader-kw: the dispatch form `:k` or `(fn [p] (k p))`, kept in the
;; state's slot 6 by core.vs prog-h-defmulti-kwr); :ms [[dispatch fn-core] …], each defmethod's dispatch value (a
;; keyword literal's text, else nil) and its fn as the analyzer's core renders it ([:fn params body]); :sig, the bound
;; multi-sig! read back from them, nil until asked and after each defmethod}. Noted by the analyzer
;; (vs.analyzer/cost-multi-note!, cost-method-note!) as it compiles each form, outside the vs. namespaces: a method the
;; analyzer of this session did not compile (one loaded from a record, one added by a call it cannot read) is not here
(def ^:private multis (atom {}))
(defn note-multi!   ;; a defmulti defined again keeps the methods noted for it: a bound over more methods is still one
  [q kw]
  (swap! multis (fn [m] (assoc m q {:kw kw :ms (v-of (:ms (get m q))) :sig nil})))
  nil)
(defn note-method! [q dv fnc]
  (when (some? (get @multis q))
    (swap! multis (fn [m] (let [e (get m q)
                                ms (if (string? dv) (v-remove (fn [x] (= dv (nth x 0))) (:ms e)) (v-of (:ms e)))]
                            (assoc m q (assoc e :ms (conj ms [dv fnc]) :sig nil))))))
  nil)
(defn- dom-kind
  "the kind a domain keyword's text t states in a definition of namespace nsn: one of dom-kinds, or a record type R of
   nsn the analyzer noted, :record/R -> \"record/<nsn>/R\" and :atom-record/R -> \"atom/record/<nsn>/R\"; else nil"
  [t nsn]
  (cond (v-some (fn [x] (= x t)) dom-kinds) t
        (s-starts? t "record/") (if (contains? @record-types (str nsn "/" (subs t 7))) (str "record/" nsn "/" (subs t 7)) nil)
        (s-starts? t "atom-record/") (if (contains? @record-types (str nsn "/" (subs t 12))) (str "atom/record/" nsn "/" (subs t 12)) nil)
        :else nil))

(defn doms
  "a definition's stated domain, from its metadata map m: :vs.cost/dom's quoted map of parameter to kind keyword, as
   [[name kind] …] sorted by name, kind a string dom-kind reads in namespace nsn (:atom/map is \"atom/map\"); [] when
   none. Throws {:vs.cost/claim-syntax …} for a name that is not one of pnames (the definition's parameters) or another
   kind"
  [m pnames nsn]
  (let [f (claim-unq (get m :vs.cost/dom))]
    (cond (nil? f) []
          (map? f) (v-sort-by (fn [d] (nth d 0))
                              (reduce (fn [acc [p k]]
                                        (let [kt (if (keyword? k) (dom-kind (subs (str k) 1) nsn) nil)]
                                          (if (and (symbol? p) (some? kt) (v-some (fn [x] (= x (name p))) pnames))
                                            (conj acc [(name p) kt])
                                            (bad-claim {:vs.cost/dom f}))))
                                      [] f))
          :else (bad-claim {:vs.cost/dom f}))))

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
      :let [b c] :if [a b c] :op (v-from n 4) :call (v-from n 3) :recur (v-from n 2)
      :loop (conj (v-map (fn [p] (second p)) a) b)
      nil)))

(defn- nodes-into [acc n] (reduce (fn [a m] (nodes-into a m)) (conj acc n) (kids n)))
(defn- all-nodes "body's nodes, depth first, each before its kids (tree-seq's order)" [body] (nodes-into [] body))

(defn- in?
  "is x an item of xs. Builder code reads this file (the analyzer's certificate hook, vs.analyzer/cost-def-cert), so its
   sets of names are vectors, and nothing here makes a set or calls one: a set literal of items is (hash-set …), whose
   vs.core/vs-hash-set calls conj-slab-arm, and the pair has no row for it. MEASURED (pair P2 of ts/unit-7, 2026-12-14):
   every certificate the analyzer asked for stopped `X 2 0 1217 vs.core/conj-slab-arm`. A set called as a function takes
   __vs-setGetArm, which is a trap stub in that pair too (read from its names, not run)"
  [xs x]
  (if (v-some (fn [y] (= x y)) xs) true false))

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
  (let [v (v-of names) n (count v)]
    (loop [i 0 out [sh] cur sh]
      (if (< i n)
        (let [nx (conj cur (nth v i))] (recur (inc i) (conj out nx) nx))
        out))))

(defn- sized
  "|x| of an argument: a parameter's size, a non-negative integer constant's value; nil for anything else"
  [params sh [_ k a]]
  (cond (and (= :var k) (in? params a) (not (in? sh a))) (lf [0 1] {a [1 1]})
        (and (= :const k) (integer? a)) (if (> a cap) (none! :overflow 1) (lf [(if (< a 0) 0 a) 1] {}))
        :else nil))

(defn- recurs-into [acc m]
  (let [acc (if (= :recur (second m)) (conj acc m) acc)]
    (if (= :loop (second m)) acc (reduce (fn [a x] (recurs-into a x)) acc (kids m)))))
(defn- recurs
  "the :recur nodes under n that belong to the loop n is the body of: n and its nodes depth first, an inner loop's
   kids not walked"
  [n]
  (recurs-into [] n))

(defn- tails [nm n]
  (let [[_ k a b c] n]
    (case k
      :if (let [x (tails nm b) y (tails nm c)] (when (and x y) (v-cat x y)))
      :let (when (not= a nm) (tails nm c))
      [n])))

;; counted's tests, defns and not locals: a closure in the compiler's corpus captures at most four values. One over more is
;; packed through vs-vector, whose host leg in the linked builder is the INTRINSIC stub (C, ts/mailbox out/all.md
;; 2026-12-14 11:10 PM ET: pair 9a1914f9 stopped every `vs run` at `RUN-TRIP form 0 vs.core/conj-slab-arm`, and
;; counted -> DIRECT/shape-5 -> vs-vector was one of the callers; backend.vs d-sc-wrap is the precedent). steps? as a local
;; captured nm, x, body and the local op? and me?: five
(defn- op-n? [n o argc] (and (= :op (second n)) (= o (nth n 2)) (= (+ 4 argc) (count n))))
(defn- var-is? [[_ k a] nm] (and (= :var k) (= a nm)))

(defn- counted
  "[rule |t|] for a loop that counts a parameter up from a constant (R7) or walks a parameter's seq (R8), else nil"
  [params sh [_ _ binds body]]
  (let [[nm init] (first binds)
        [_ bk g x] body
        inner (v-cat sh (v-map (fn [b] (first b)) binds))
        par (fn [sh [_ k a]] (when (and (= :var k) (in? params a) (not (in? sh a))) a))
        steps? (fn [o]                                                  ;; captures nm, x, body
                 (let [ts (tails nm x)]
                   (and ts (v-every? (fn [r] (and (v-some (fn [t] (= (first t) (first r))) ts)
                                                  (< 2 (count r)) (op-n? (nth r 2) o 1) (var-is? (nth (nth r 2) 4) nm)))
                                     (recurs body)))))]
    (when (and nm (= :if bk) (all-distinct? (v-map (fn [b] (first b)) binds)))
      (cond
        (and (= :const (second init)) (integer? (nth init 2)) (<= 0 (nth init 2))
             (op-n? g "<" 2) (var-is? (nth g 4) nm) (steps? "inc"))
        (let [t (nth g 5) k (when (op-n? t "quot" 2) (nth t 5))]
          (cond (par inner t) [:R7 (lf [0 1] {(par inner t) [1 1]})]
                (and k (par inner (nth t 4)) (= :const (second k)) (integer? (nth k 2)) (< 0 (nth k 2)) (<= (nth k 2) cap))
                [:R7 (lf [0 1] {(par inner (nth t 4)) (rat 1 (nth k 2))})]))
        (and (op-n? init "seq" 1) (par sh (nth init 4)) (var-is? g nm) (steps? "next"))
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
    :mul (lf-x (get sol a zero) b)))

(defn- total [sol terms] (reduce (fn [acc t] (lf+ acc (value sol t))) zero terms))

(defn- raise [sol lhs rhs]
  (let [x (total sol rhs) o (get sol lhs)] (assoc sol lhs (if o (lf-max o x) x))))

(defn- add [st rule node lhs rhs]
  (assoc st :rows (conj (:rows st) {:rule rule :node node :lhs lhs :rhs (v-of rhs)}) :sol (raise (:sol st) lhs rhs)))

(defn- weigh [node ws sizes]
  (reduce (fn [acc [w s]] (cond (= 0 (first w)) acc (nil? s) (none! :size node) :else (lf+ acc (lf* w s))))
          zero (v-map2 (fn [w s] [w s]) (v-of ws) (v-of sizes))))

(defn- axiom [ctx node op reps sizes]
  (let [r (get (:axioms ctx) [op reps]) res (:res ctx)]
    (if (or (nil? r) (nil? (get r (:A res))))
      (none! :no-axiom node)
      (lf+ (lf (q (get r (:A res))) {}) (weigh node (v-map (fn [x] (q x)) (get r (:B res))) sizes)))))

(defn- fn-arg
  "@j's value at a call: argument x a definition's value (\"#'q\", cir-walk :other) whose `r` bound in callees is a
   constant, that constant; else nil"
  [x callees r]
  (let [a (nth x 2)
        b (if (and (= :const (nth x 1)) (string? a) (s-starts? a "#'")) (get (get callees (subs a 2)) r) nil)]
    (if (and (some? b) (= 0 (count (m-keys (:coef b))))) (lf (:const b) {}) nil)))

(defn- factor
  "a callee bound's factor at a call (cx {:xs :sizes :callees :r}): $j the size of argument j, @j the cost of a call of
   argument j (fn-arg); nil when it has none"
  [nm cx]
  (let [j (s-long (subs nm 1)) xs (v-of (:xs cx))]
    (cond (or (nil? j) (< j 0) (<= (count xs) j)) nil
          (s-starts? nm "$") (nth (v-of (:sizes cx)) j)
          (s-starts? nm "@") (fn-arg (nth xs j) (:callees cx) (:r cx))
          :else nil)))

;; a callee's bound f at a call: each term's monomial is its factors' product (factor); a factor with no value, no bound
(defn- callee [node f xs sizes callees r]
  (when (nil? f) (none! :callee node))
  (let [cx {:xs xs :sizes sizes :callees (m-of callees) :r r}]
    (reduce (fn [acc [k w]]
              (let [nms (s-split k "," 0) vs (v-map (fn [nm] (factor nm cx)) nms)]
                (when (v-some (fn [x] (and (nil? (second x)) (s-starts? (first x) "$"))) (v-map2 (fn [nm v] [nm v]) nms vs))
                  (none! :size node))
                (when (v-some (fn [v] (nil? v)) vs) (none! :callee node))
                (lf+ acc (lf* w (reduce (fn [p v] (lf-x p v)) (lf [1 1] {}) vs)))))
            (lf (:const f) {}) (v-of (:coef f)))))

;; ── what the runtime allocates for a call (§2.4b): S1-S6 ────────────────────────────────────────────────────────
(defn- results
  "the nodes whose value can be n's: through an if's branches, a let's body and a loop's exits; a recur is none"
  [n]
  (let [[_ k _ b c] n]
    (case k
      :if (v-cat (results b) (results c))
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
  (cond (= :const k) (and (string? a) (s-starts? a "#'"))   ;; a definition's value ("#'q"): a heap value a scope may keep
        (= :recur k) false
        (= :var k) (not (in? (:raws ctx) a))
        (= :op k) (nil? (scalar ctx a b))
        (= :call k) (not= a (:self ctx))
        :else true))

(defn- fresh-src?
  "raw-result?'s test of one node: is it a number made in raw flight, a local judged by its sources in src (seen: the
   locals on the way, a cycle through them adds nothing)"
  [ctx src seen [_ k a b]]
  (case k
    :const (integer? a)
    :op (= "number" (scalar ctx a b))
    :var (or (in? seen a)
             (and (m-has? src a) (v-every? (fn [x] (fresh-src? ctx src (conj seen a) x)) (get src a))))
    false))

(defn- raw-result?
  "whether every value the definition answers is a number made in raw flight: an integer constant, an op whose row
   answers a number, a local all of whose sources are (a let's init; a loop's init and its recurs' args). A local bound
   to a parameter is not, even one some op takes raw (MEASURED, U7 §5 probes 14-15: a let of a parameter answers the
   parameter's own box; a loop counting from a parameter answers a fresh box at 100,000 and, past 2^31, the
   parameter's box, carried in a keep block). A self call answers what the others do. Then the definition answers raw,
   and the box its number is put in on the way back through a fn value is the call shape's, the harness's row
   (vs.cost.pin/call-shape; U7 §2.7, §7 Q10 ruling (ii)), which no rule charges. vs.cost.check's raw? is the same test"
  [ctx body]
  (let [ls (v-remove (fn [[_ k a]] (and (= :call k) (= a (:self ctx)))) (results body))]
    (and (< 0 (count ls)) (v-every? (fn [n] (fresh-src? ctx (:src ctx) [] n)) ls))))

(defn- local-srcs
  "each let- or loop-bound name's sources in body: a let's init; a loop's init and its recurs' args (raw-result? and
   arg-raw? read it, as with-facts' :src)"
  [body]
  (let [add (fn [m [nm x]] (conj-at m nm x))]
    (reduce (fn [m [_ k a b]]
              (case k
                :let (add m [a b])
                :loop (reduce add (reduce add m a)
                              (v-mapcat (fn [r] (v-map2 (fn [[nm] x] [nm x]) a (v-from r 2))) (recurs b)))
                m))
            {} (all-nodes body))))

(defn- arg-raw?
  "S7: may call argument x be a number in raw flight, which the call boxes on its way into the callee's generic entry: a
   constant past the permanent boxes, or a local no op holds whose sources are fresh numbers (raw-result?'s test; a
   parameter is its own box, already made). MEASURED before (2026-12-16, pair pmt4 8f583ced2c4e2f53): (defn down3 [n]
   (if (< n 1) 0 (let [m (dec n)] (down3 m)))) was certified bound 0 and read 0 blocks at n = 1,000 and 68,899 at
   100,000 — class 3 34,464, a box of each m past 65,535, all freed; class 5 34,435"
  [ctx x]
  (let [k (second x)]
    (cond (= :const k) (raw-number? ctx x)
          (= :var k) (if (raw-number? ctx x) (fresh-src? ctx (:src ctx) [] x) false)
          :else false)))

(defn- with-facts
  "ctx with what S1-S6 read: :held (the parameters and every name an op takes as \"any\" or \"box\"), :raws (the names
   some op takes as \"raw\", less those held), :boxed (unless raw-result?, the results that may answer a raw number:
   S6, their box made in the body) and :heap"
  [ctx body]
  (let [ops (v-filter (fn [n] (= :op (second n))) (all-nodes body))
        named (fn [want] (v-mapcat (fn [n] (v-keep (fn [[rep x]] (when (and (in? want rep) (= :var (second x))) (nth x 2)))
                                                   (v-map2 (fn [r x] [r x]) (v-of (nth n 3)) (v-from n 4))))
                                   ops))
        held (v-cat (named ["any" "box"]) (:params ctx))
        c (assoc (assoc ctx :held held :raws (v-remove (fn [nm] (in? held nm)) (named ["raw"]))) :src (local-srcs body))
        rs (results body)]
    (assoc c
           :boxed (if (raw-result? c body) [] (v-map (fn [n] (first n)) (v-filter (fn [n] (raw-number? c n)) rs)))
           :heap (if (v-some (fn [n] (heap-value? c n)) rs) true false))))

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
        out (v-cat (if (= 1 i) [(ax "sigma/node" [] []) (ax "sigma/entry" [] [])] [(ax "sigma/node" [] [])])
                   (if (in? (:boxed ctx) i) [(ax "scope/box" [] [])] []))]
    (v-cat out
           (cond
             (= :op k) (if (:holds (get (:axioms ctx) [a b])) [(ax "scope/keep" [] [])] [])
             (= :call k) (v-cat (if (or (not= a (:self ctx)) (:heap ctx)) [(ax "scope/keep" [] [])] [])
                                ;; S7: each argument that may be a raw number, boxed into the callee (arg-raw?)
                                (v-keep (fn [x] (when (arg-raw? ctx x) (ax "scope/box" [] []))) (v-from n 3)))
             (= :let k) (if (or (= :call (second b)) (:fresh (op-row b))) [(ax "scope/drop" [] [])] [])
             (= :recur k) (v-keep (fn [x] (when (:holds (op-row x)) (ax "scope/supersede" [] []))) (v-from n 2))
             (= :loop k)
             (v-cat
               (v-cat
                 (if (v-some (fn [[nm]] (held? nm)) a) [(ax "scope/carry" [] [])] [])
                 (v-keep (fn [[nm x]]
                           (when (held? nm)
                             (cond (= :var (second x)) (ax "scope/builder" ["any"] [(sized (:params ctx) sh x)])
                                   (and (= :op (second x)) (= "vector" (nth x 2)) (= [] (nth x 3))) (ax "scope/builder" [] [])
                                   (and (= :op (second x)) (= "map" (nth x 2)) (= [] (nth x 3))) (ax "scope/map-builder" [] [])
                                   :else nil)))
                         a))
               (if (v-some (fn [m] (heap-value? ctx m)) (results b)) [(ax "scope/keep" [] [])] []))
             :else []))))

;; node n's row of a rule: lhs its c-variable, rhs the terms given and its scope terms. A defn walk's row closure calls, so
;; that closure captures three values (ctx sh n); as a body of its own it captured ctx cv i n sh, five, packed through
;; vs-vector's INTRINSIC stub in the linked builder (counted's note above)
(defn- row-at [ctx sh n st rule rhs]
  (add st rule (first n) (str (:c (:res ctx)) (first n)) (v-cat rhs (scope-terms ctx sh n))))

;; ── a test the domain decides (U7 §2.8, the vec-assoc and char-scan unit) ──────────────────────────────────────
;; A type predicate's row may say what it answers for a receiver of a stated kind (vs.cost.axioms :true-of, :false-of):
;; (vector? v) for v a vector, (rt-map? s) for s a text. An :if whose test that decides runs one arm, and only that arm
;; is costed (R4), kept or read for purity; the other stays in the CIR as written. vs.cost.check re-derives the same.
(defn- cir-kind
  "the stated kind of CIR node x (vs.cost.check's kind): a parameter's domain, a vector or map literal's own kind, a
   deref-atom's content kind; else nil"
  [ctx x]
  (case (second x)
    :var (get (:dom ctx) (nth x 2))
    :op (cond (in? ["vector" "map"] (nth x 2)) (nth x 2)
              (and (= "deref-atom" (nth x 2)) (< 4 (count x)))
              (let [y (cir-kind ctx (nth x 4))] (if (and (string? y) (s-starts? y "atom/")) (subs y 5) nil))
              :else nil)
    :if (let [y (cir-kind ctx (nth x 3))] (if (= y (cir-kind ctx (nth x 4))) y nil))   ;; both arms of one kind, as the checker's
    nil))
(defn- tv
  "the value, :true or :false, of CIR test node x that its receiver's stated kind decides, else nil"
  [ctx x]
  (case (second x)
    :const (if (in? [:true :false] (nth x 2)) (nth x 2) nil)
    :if (let [t (tv ctx (nth x 2))] (cond (= t :true) (tv ctx (nth x 3)) (= t :false) (tv ctx (nth x 4)) :else nil))
    :op (let [r (get (:axioms ctx) [(nth x 2) (nth x 3)]) y (if (< 4 (count x)) (cir-kind ctx (nth x 4)) nil)]
          (cond (nil? y) nil
                (in? (or (:true-of r) []) y) :true
                (in? (or (:false-of r) []) y) :false
                :else nil))
    nil))
(defn- arms "n's kids, less the arm a decided test (tv) never runs" [ctx n]
  (let [t (if (= :if (second n)) (tv ctx (nth n 2)) nil)]
    (cond (= t :true) [(nth n 2) (nth n 3)] (= t :false) [(nth n 2) (nth n 4)] :else (kids n))))
(defn- live-into "acc and n's nodes in all-nodes' order, less those of an arm a decided test never runs (arms)" [ctx acc n]
  (reduce (fn [a m] (live-into ctx a m)) (conj acc n) (arms ctx n)))

(defn- walk [ctx st sh n]
  (let [[i k a b c] n
        res (:res ctx)
        params (:params ctx)
        cv (fn [m] (str (:c res) (first m)))
        vars (fn [xs] (v-map (fn [x] [:var (cv x)]) xs))
        down (fn [st sh xs] (reduce (fn [st x] (walk ctx st sh x)) st xs))
        row (fn [st rule rhs] (row-at ctx sh n st rule rhs))
        sizes (fn [xs] (v-map (fn [x] (sized params sh x)) xs))]
    (case k
      (:var :const) (row st :R1 [])                                                      ;; R1, S6, σ
      :any (none! :any i)                                                                 ;; R11
      :fn (row st :R10 [[:lf (axiom ctx i "fn" [] [])]])
      :let (row (walk ctx (walk ctx st sh b) (conj sh a) c) :R3 (vars [b c]))
      :if (let [xs (v-from (arms ctx n) 1) st (down st sh (v-cat [a] xs))]              ;; R4, each arm the test runs
            (reduce (fn [st m] (row st :R4 (vars [a m]))) st xs))
      :recur (let [xs (v-from n 2)] (row (down st sh xs) :R6 (vars xs)))
      :op (let [xs (v-from n 4)]
            (row (down st sh xs) :R2 (v-cat [[:lf (axiom ctx i a b (sizes xs))]] (vars xs))))
      :call (let [xs (v-from n 3)
                  st (down st sh xs)]
              (if (= a (:self ctx))                                                       ;; R12: solved at zero
                (row (conj-at st :self i) :R12 (v-cat [[:lf zero]] (vars xs)))
                (row st :R5 (v-cat [[:lf (if (s-starts? a "@")                                   ;; THE PARAMETER CALL
                                           (lf+ (axiom ctx i "call/value" [] []) (lf [0 1] {a [1 1]}))
                                           (callee i (get (get (:callees ctx) a) (:name res)) xs (sizes xs) (:callees ctx) (:name res)))]]
                                   (vars xs)))))
      :loop (let [names (v-map (fn [p] (first p)) a)
                  inits (v-map (fn [p] (second p)) a)
                  st (reduce (fn [st [x s]] (walk ctx st s x)) st (v-map2 (fn [x s] [x s]) inits (scopes sh names)))
                  st (walk ctx st (v-cat sh names) b)
                  [_ bk g x y] b
                  t (counted params sh n)
                  [z e] (cond (not= :if bk) [[b] nil]
                              (= 0 (count (recurs y))) [[g x] y]
                              (= 0 (count (recurs x))) [[g y] x]
                              :else [[b] nil])]
              (if t
                (let [p (str (:p res) i)
                      st (add st (first t) i p (conj (vars [g x]) [:lf (axiom ctx i "sigma/node" [] [])]))]   ;; σ: a trip's own
                  (row st (first t) (v-cat [[:mul p (second t)]] (vars (v-cat [g y] inits)))))
                (do (when-not (lf-zero? (total (:sol st) (vars z))) (none! :loop i))      ;; R9, or no bound
                    (row (conj-at st :rows {:rule :R9 :node i :zero (vars z)})
                         :R9 (vars (v-cat (if e [e] []) inits)))))))))

;; pass's try body as a defn: a try's body is a closure over what it reads, and this one read res table callees self ps
;; body, six, packed through vs-vector's INTRINSIC stub in the linked builder (C 2026-12-14 11:10 PM ET: pass ->
;; DIRECT/shape-6 -> vs-vector; counted's note above). The try now captures four: res cir table callees
(defn- pass-solved [res cir table cd]   ;; cd {:callees … :dom …}: four captured, as before
  (let [[_ _ self ps body] cir
        st (walk (with-facts {:res res :params (vec ps) :self self :axioms table :callees (:callees cd) :dom (:dom cd)} body)
                 {:rows [] :sol {} :self []} [] body)
        ns (all-nodes body)]
    (when (and (< 0 (count (:self st))) (not (lf-zero? (get (:sol st) (str (:c res) 1)))))
      (none! :recursion (first (:self st))))
    {:rows (:rows st)
     :vars (v-cat (v-map (fn [n] (str (:c res) (first n))) ns)
                  (v-keep (fn [n] (let [p (str (:p res) (first n))] (when (m-has? (:sol st) p) p))) ns))}))

(defn- pass
  "one resource's constraints over the definition, solved: {:rows :sol :vars} or {:none reason :node n}"
  [res cir table cd]
  (try
    (pass-solved res cir table cd)
    (catch :default e
      (if-let [x (::none (ex-data e))] {:none (first x) :node (second x)} (throw e)))))

(defn constraints
  "the linear program of a definition's CIR: {:resources [\"blocks\" …] :vars [\"c.1\" … \"p.1\" …] :rows [{:rule :R7
   :node 1 :lhs \"p.1\" :rhs […]} …]}, or {:none reason :node n} when the rules give no blocks bound — reason one of
   :any :recursion :no-axiom :loop :size :callee :overflow. `table` nil is vs.cost.axioms/rows; `callees` maps a
   callee's qualified name to {\"blocks\" lf \"c15\" lf \"sigma\" lf \"kept\" lf}, each over $0 $1 …, its parameters by
   position. c15 and sigma are each listed when their pass bounds them: a loop the rules do not count (R9) and a self
   call bound no σ, since a trip and a call each cost σ. `dom` the stated domain, {param kind} (nil: none): a test it
   decides runs one arm (tv)"
  [cir table callees dom]
   (let [table (or table axioms/rows)
         cd {:callees (or callees {}) :dom (or dom {})}
         bl (pass (nth resources 0) cir table cd)
         more (if (:none bl)
                []
                (v-keep (fn [res] (let [x (pass res cir table cd)] (when-not (:none x) (assoc x :name (:name res)))))
                        (v-from resources 1)))]
     (if (:none bl)
       bl
       {:resources (v-cat ["blocks"] (v-map (fn [x] (:name x)) more))
        :vars (v-cat (:vars bl) (v-mapcat (fn [x] (:vars x)) more)) :rows (v-cat (:rows bl) (v-mapcat (fn [x] (:rows x)) more))})))

(defn solve
  "the least solution of a program `constraints` answered: {var form}"
  [lp]
  (reduce (fn [sol r] (if (:lhs r) (raise sol (:lhs r) (:rhs r)) sol))
          (m-of (v-map (fn [v] [v zero]) (:vars lp)))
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
      :var (cond (m-has? sh a) (get sh a) (in? (:params ctx) a) zero :else all)
      :let (kept ctx (assoc sh a (kept ctx sh all b)) all c)
      :loop (kept ctx (reduce (fn [m [nm]] (assoc m nm (if (in? (:raws ctx) nm) zero all))) sh a) all b)   ;; a raw local holds nothing
      :if (let [ks (v-map (fn [m] (kept ctx sh all m)) (v-from (arms ctx n) 1))]     ;; each arm the test runs
            (if (v-every? (fn [x] (some? x)) ks) (reduce (fn [x y] (lf-max x y)) (first ks) (v-from ks 1)) nil))
      :op (let [r (get (:axioms ctx) [a b])]
            (cond (or (nil? r) (nil? (:kept r))) all
                  (:holds r) (with (lf (q (:kept r)) {}) (v-from n 4))
                  :else (lf (q (:kept r)) {})))
      :call (let [xs (v-from n 3)
                  pc (s-starts? a "@")   ;; THE PARAMETER CALL: the answer's box (call/value's :kept) and what g's call keeps
                  f (cond (= a (:self ctx)) nil
                          pc (lf (q (:kept (get (:axioms ctx) ["call/value" []]))) {a [1 1]})
                          :else (get (get (:callees ctx) a) "kept"))]
              (cond (nil? f) all
                    pc (with f xs)
                    :else (with (callee (first n) f xs (v-map (fn [x] (sized (:params ctx) sh x)) xs) (:callees ctx) "kept") xs)))
      all)))

(defn- pure? [ctx ns]
  (v-every? (fn [[_ k a b]]
              (case k
                :any false
                :op (some? (get (:axioms ctx) [a b]))
                :call (or (= a (:self ctx)) (s-starts? a "@") (some? (get (get (:callees ctx) a) "kept")))
                true))
            ns))

;; ── the certificate (§2.6) ──────────────────────────────────────────────────────────────────────────────────────
(defn- claim-text [[k x]]
  (case k
    (:alloc :sigma) (str "cost claim " (name k) " " (lf-text x))
    :sink-only (str "cost claim sink-only " x)
    (str "cost claim " (name k))))

(defn- rec-of "the record type q a domain kind names, \"record/<q>\" or \"atom/record/<q>\", else nil" [kd]
  (cond (s-starts? kd "record/") (subs kd 7) (s-starts? kd "atom/record/") (subs kd 12) :else nil))
(defn- rec-new "the record type q CIR node x constructs, [i :op \"record\" reps [j :const q] …], else nil" [x]
  (if (and (= :op (nth x 1)) (= "record" (nth x 2))) (nth (nth x 4) 2) nil))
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
         dm (m-of (v-of (:dom opts)))
         lp (constraints cir table callees dm)
         head (fn [rs] (str "cost v1 resources=" (v-join "," rs) " axioms="
                            (if (:axioms opts) (axioms/id-of table) (axioms/axioms-id))))
         cir-line (str "cost cir " (pr-str cir))
         ;; the stated domain (§2.8 (B)): the claims below are proved for it alone
         dom-lines (v-map (fn [d] (str "cost dom " (nth d 0) " " (nth d 1))) (v-of (:dom opts)))
         ;; and the declared fields of each record type it or a constructor in the body names, which the checker reads
         dom-lines (v-cat dom-lines (v-map (fn [q] (str "cost fields " q " " (v-join " " (get @record-types q []))))
                                           (v-sort (v-distinct (v-cat (v-keep (fn [d] (rec-of (nth d 1))) (v-of (:dom opts)))
                                                                      (v-keep rec-new (all-nodes (nth cir 4))))))))
         claim-lines (v-map (fn [c] (claim-text c)) (:claims opts))]
     (v-join
       "\n"
       (if (:none lp)
         (v-cat (v-cat (v-cat [(head ["blocks"]) cir-line] dom-lines) [(str "cost none " (:none lp) " " (:node lp))]) claim-lines)
         (let [sol (solve lp)
               [_ _ self ps body] cir
               ns (all-nodes body)
               ctx (with-facts {:params (vec ps) :self self :axioms table :callees callees :dom dm} body)
               ;; and each definition passed as a value ("#'q"), whose bounds a parameter call of the callee takes (@j)
               called (v-sort (v-distinct (v-keep (fn [[_ k a]] (cond (and (= :call k) (not= a self) (not (s-starts? a "@"))) a
                                                                      (and (= :const k) (string? a) (s-starts? a "#'")) (subs a 2)
                                                                      :else nil))
                                                  ns)))
               ;; S8: a body that stores a value into an argument (an op whose row :stores, reset-atom) may leave any
               ;; block it allocated reachable from that argument, so what it keeps is all it allocates
               st? (v-some (fn [x] (and (= :op (nth x 1)) (:stores (get table [(nth x 2) (nth x 3)])))) ns)
               k (when (pure? ctx (live-into ctx [] body))   ;; each node a decided test runs; and the result's own box (S6)
                   (try (some-> (if st? (get sol "c.1") (kept ctx {} (get sol "c.1") body))
                                (lf+ (if (< 0 (count (:boxed ctx))) (lf [1 1] {}) zero))
                                (capped (get sol "c.1")))
                        (catch :default _ nil)))
               out (v-cat [(head (:resources lp)) cir-line] dom-lines)
               ;; each callee's bounds, then its stated domain: the caller took them for arguments of those kinds
               out (v-cat out (v-mapcat (fn [f] (v-cat (v-keep (fn [r] (let [x (get (get callees f) r)]
                                                                          (when x (str "cost callee " f " " r " " (lf-text x)))))
                                                                ["blocks" "c15" "sigma" "kept"])
                                                        (v-map (fn [d] (str "cost callee " f " dom " (nth d 0) " " (nth d 1)))
                                                               (v-of (get (get callees f) "dom")))))
                                        called))
               out (v-cat out (v-map (fn [v] (str "cost lp " v " " (lf-text (get sol v)))) (:vars lp)))
               out (conj out (str "cost bound blocks " (lf-text (get sol "c.1"))))
               out (if (in? (:resources lp) "c15") (conj out (str "cost bound c15 " (lf-text (get sol "b.1")))) out)
               out (if (in? (:resources lp) "sigma") (conj out (str "cost bound sigma " (lf-text (get sol "s.1")))) out)
               out (if k (conj out (str "cost kept blocks " (lf-text k))) out)]
           (v-cat out claim-lines))))))

(def ^:private claim-kws   ;; a word of a certificate line -> its keyword, without keyword by name
  {"alloc" :alloc "sigma" :sigma "sink-only" :sink-only "no-alloc" :no-alloc "balanced" :balanced "unboxed" :unboxed
   "c15" :c15 "any" :any "recursion" :recursion "no-axiom" :no-axiom "loop" :loop "size" :size "callee" :callee
   "overflow" :overflow})
(defn- kw-of [s] (let [k (get claim-kws s)] (if (nil? k) (keyword s) k)))

(defn- claim-of [s]
  (let [ws (s-split s " " 2) k (nth ws 0) r (if (< 1 (count ws)) (nth ws 1) nil)]
    (cond (or (= "alloc" k) (= "sigma" k)) [(kw-of k) (lf-of r)]
          (= "sink-only" k) [:sink-only (s-long r)]
          :else [(kw-of k)])))

(defn- cert-line
  "[k r] of a certificate line `cost <k> <r>` (k lowercase letters and digits, r not empty), else nil"
  [line]
  (when (s-starts? line "cost ")
    (let [n (count line)
          i (loop [i 5] (cond (>= i n) nil
                              (= " " (subs line i (inc i))) i
                              (let [c (s-code line i)] (or (and (<= 97 c) (<= c 122)) (and (<= 48 c) (<= c 57)))) (recur (inc i))
                              :else nil))]
      (when (and i (< 5 i) (< (inc i) n)) [(subs line 5 i) (subs line (inc i))]))))

(defn- cert-lines "text's lines (split-lines: \\n or \\r\\n), the blank ones dropped" [text]
  (v-remove (fn [l] (s-blank? l))
            (v-map (fn [l] (if (and (< 0 (count l)) (= "\r" (subs l (dec (count l))))) (subs l 0 (dec (count l))) l))
                   (s-split text "\n" 0))))

(defn- parse-cert
  "parse-certificate's work; cir, when not nil, is the certificate's own CIR, taken for its `cost cir` line in place of
   reading the line back (the analyzer's path: it holds the CIR it wrote)"
  [text cir]
  (reduce
    (fn [c line]
      (let [kr (cert-line line)
            k (when kr (nth kr 0))
            r (when kr (nth kr 1))
            ws (if r (s-split r " " 3) [])
            a (when (< 0 (count ws)) (nth ws 0))
            b (when (< 1 (count ws)) (nth ws 1))
            d (when (< 2 (count ws)) (nth ws 2))
            after (fn [] (subs r (inc (count a))))]
        (case k
          "v1" (let [i (s-index r " " 0)
                     rs (when (and i (s-starts? r "resources=")) (subs r 10 i))
                     ax (when (and rs (s-starts? (subs r (inc i)) "axioms=")) (subs r (+ i 8)))]
                 (assoc c :resources (when rs (s-split rs "," 0)) :axioms ax))
          "cir" (assoc c :cir (if (nil? cir) (read-string r) cir))
          "lp" (assoc c :lp (assoc (:lp c) a (lf-of (after))))
          "bound" (assoc c (if (= "blocks" a) :bound (kw-of a)) (lf-of (after)))
          "kept" (assoc c :kept (lf-of (after)))
          "callee" (assoc c :callees (assoc (:callees c) a (assoc (get (:callees c) a {}) b
                                                                   (if (= "dom" b) (conj (v-of (get (get (:callees c) a) "dom")) (s-split d " " 2)) (lf-of d)))))
          "dom" (conj-at c :dom [a b])
          "claim" (conj-at c :claims (claim-of r))
          "none" (assoc c :none [(kw-of (subs a 1)) (s-long b)])
          c)))
    {:lp {} :callees {} :claims []}
    (cert-lines text)))

(defn parse-certificate
  "a certificate's lines as data: {:resources […] :axioms id :cir :lp {\"c.1\" lf …} :bound lf :c15 lf :kept lf
   :callees {name {resource lf}} :claims […] :none [reason node]} — the keys its lines give"
  [text]
  (parse-cert text nil))

(defn- sig-of-cert [c]
  (let [ps (v-of (nth (:cir c) 3))
        pos (m-of (v-map2 (fn [p j] [p (str "$" j)]) ps (v-range (count ps))))
        ;; a monomial's factors by position, sorted: "l,n" -> "$0,$1"; @g, the cost of a call of g, -> "@0"
        mono-at (fn [k] (v-join "," (v-sort (v-map (fn [f] (if (s-starts? f "@") (str "@" (subs (get pos (subs f 1) "$?") 1)) (get pos f f)))
                                                   (s-split k "," 0)))))
        by-pos (fn [x] (when x (lf (:const x) (m-of (v-map (fn [[k v]] [(mono-at k) v]) (:coef x))))))]
    (when (:bound c)
      (m-of (v-remove (fn [[_ v]] (nil? v))
                      [["blocks" (by-pos (:bound c))] ["c15" (by-pos (:c15 c))] ["sigma" (by-pos (:sigma c))]
                       ["kept" (by-pos (:kept c))]
                       ["dom" (when (< 0 (count (v-of (:dom c)))) (v-map (fn [d] [(get pos (nth d 0)) (nth d 1)]) (:dom c)))]])))))

(defn sig-of
  "a certificate as a callee's entry in `callees`: its bounds and kept form with each parameter renamed to its
   position ($0 $1 …), or nil for a certificate with no blocks bound"
  [text]
  (sig-of-cert (parse-certificate text)))

;; ── a declared claim is proved or refused (§2.2) ────────────────────────────────────────────────────────────────
(defn- unproved
  "nil when the certificate c proves the claim, else [why node]"
  [c [k x]]
  (let [b (:bound c)
        lost (fn [] (let [[r n] (:none c)] [(if (or (= :recursion r) (= :any r)) r :no-bound) n]))]
    (case k
      :sigma (cond (nil? b) (lost) (nil? (:sigma c)) [:no-bound 1] (not (lf<= (:sigma c) x)) [:exceeds 1])
      :unboxed (v-some (fn [n] (when (and (= :op (second n)) (in? (nth n 3) "box")) [:exceeds (first n)]))
                       (all-nodes (nth (:cir c) 4)))
      :balanced (when-not (:kept c) (if b [:no-bound 1] (lost)))
      :sink-only (cond (nil? x) [:no-bound 1] (nil? b) (lost) :else nil)   ;; the per-node proof is the checker's
      :no-alloc (cond (nil? b) (lost) (not (and (lf-zero? b) (lf-zero? (:c15 c)))) [:exceeds 1])
      :alloc (cond (nil? b) (lost) (not (lf<= b x)) [:exceeds 1]))))


;; ── cir-of: a definition's typed core -> its CIR (§2.3; step 5) ─────────────────────────────────────────────────
;; The typed core is the analyzer's data rendering of one analyzed single-arity definition with unit 1's slot facts
;; (vs.analyzer/cost-core-of), since unit 1 records no typed core of its own (§6). Its nodes:
;;   [:defn q [[slot name type] …] body]      the params; type: unit 1's slot text, or nil
;;   [:local slot name type]  [:let [[slot name type init] …] body]  [:loop [[slot name type init] …] body]
;;   [:lit kind value]   value: an integer's, else nil;  [:lit "kw" length text]   a keyword's printed length and text
;;   [:if t th el]  [:call "<fn var name>" [arg …]]  [:self [arg …]]  [:recur [arg …]]  [:vector [item …]]
;;   [:do [form …]]  [:lcall slot [arg …]]   a call of the let-bound fn literal in slot
;;   [:fn params body]   a single-arity fn literal, read where it is called (:lcall); [:fn []] any other
;;   [:other "<op>"]
;; The reps follow §2.3's rule: an argument is "raw" only in a position the rung consumes (a let or loop init, a recur
;; argument, an operand of a consumed op, an if test, an arm of a consumed if, a loop's exit); an op in value position
;; (the result outside a loop, a call's argument, a collection item) takes "box". A receiver-dispatching op (conj, count)
;; is written only on a receiver unit 1 types as a vector (or a node that makes one), else :any (§2.10 row 5).

(def ^:private num-ops
  {"vs.core/num-add" "+" "vs.core/num-sub" "-" "vs.core/num-mul" "*" "vs.core/num-inc" "inc" "vs.core/num-dec" "dec"
   "vs.core/num-quot" "quot" "vs.core/num-rem" "rem" "vs.core/num-lt" "<" "vs.core/num-lte" "<=" "vs.core/num-gt" ">"
   "vs.core/num-gte" ">=" "vs.core/num-band" "bit-and" "vs.core/num-bor" "bit-or" "vs.core/num-bxor" "bit-xor"
   "vs.core/num-even?" "even?"
   ;; THE TEXT CURSOR's reads (analyzer.vs tc-read, U7 §2.8): a long of its operand, its int? test, a byte at an address
   "vs.core/num-long" "long" "vs.core/num-int?" "int?" "mmap/u8" "u8"})

(defn- vec-type? [t] (and (string? t) (or (s-starts? t "[:vec ") (s-starts? t "[:tuple"))))
(defn- num-type? [t] (or (= ":long" t) (= ":double" t)))
(defn- non-num-type? [t] (and (string? t) (not (num-type? t)) (not (s-starts? t "t")) (not (s-starts? t "[:any"))))

(defn- bind-name!
  "a binder's CIR name, renamed apart where it binds (§2.3): the k-th binding of a source name in the definition gets a
   '<k> suffix. Named per binding, not per slot: the analyzer hands a closed scope's slot to a later binder, so a
   slot-keyed table gave both binders one name — MEASURED 2026-12-15 on the base 40a0bda9b5e's records, 1,177
   certificates vs.cost.check refused :cir-order (vs.macros/-sig-arities: loop `k`, then `(let [k …])`, one slot)"
  [st nm]
  (let [seen (get @st ::seen {}) k (get seen nm 0)]
    (reset! st (assoc @st ::seen (assoc seen nm (inc k))))
    (if (= 0 k) nm (str nm "'" k))))

;; ── ZH read back (§2.3) ──────────────────────────────────────────────────────────────────────────────────────────
;; In a program namespace ZH (vs.analyzer zh-walk-top, before analysis) rewrites a loop accumulator seeded by [] or by a
;; local to its transient twin, and THE TRANSIENT WRITE DOOR (analyzer td-form) each (conj! t x) to
;; (let [r__tdN (vs.core/rt-conj-door t x)] (if (vs.core/rt-same? r__tdN t) r__tdN (vs.core/prog--conj!--2 t x)));
;; the loop's exit is (let [v (persistent! v)] …) or (persistent! v). The CIR is the loop as written — the seed, conj,
;; the local — which the S3 builder rows charge as ZH runs it: u7_scope_bookkeeping_test pins that CIR against this
;; machine. Read back only for a loop local ZH bound to (transient x); an explicit transient elsewhere stays :any.
;; MEASURED before (2026-12-16, pair pmt4 8f583ced2c4e2f53): conj_loop_bound's conj-loop, compiled in its test
;; namespace, read `cost none :any 3` ([3 :any "no-axiom clojure.core/transient"], the door's three no-axiom calls,
;; [18 :any "no-axiom clojure.core/persistent!"], [19 :any "count-receiver"]); the core's shapes: zh-walk-top then
;; vs-analyze of the same defn.
(defn- empty-map? "is core node x the empty map literal, (vs.core/rt-kvmap-own nil) (analyzer.vs lu-literal-form)" [x]
  (and (= :call (first x)) (= "vs.core/rt-kvmap-own" (second x)) (= 1 (count (nth x 2)))
       (= :lit (first (first (nth x 2)))) (= "null" (second (first (nth x 2))))))
(defn- zh-seed
  "x when the loop init is (clojure.core/transient x) of an empty vector or map literal or a local, else nil"
  [init]
  (if (and (= :call (first init)) (= "clojure.core/transient" (second init)) (= 1 (count (nth init 2))))
    (let [x (first (nth init 2))]
      (if (or (= :local (first x)) (and (= :vector (first x)) (= 0 (count (second x)))) (empty-map? x)) x nil))
    nil))
(defn- zh-local? "is core node x a loop local ZH bound to its transient (its env entry has :zh)" [env x]
  (if (= :local (first x)) (some? (:zh (get env (second x)))) false))
(defn- zh-door
  "the as-written (conj t x) or (assoc! t k x) of a write door over a ZH local, a [:let [[slot name type
   (rt-conj-door t x)]] (if (rt-same? …) …)] (rt-assoc-door t k x), else nil. A transient map's door is read as the
   write it runs, assoc! in place, which its row bounds (the transient vector's is read as the conj it was written,
   which the conj rows and S3's builder row bound)"
  [env n]
  (let [bs (second n)]
    (if (= 1 (count bs))
      (let [init (nth (first bs) 3) body (nth n 2) as (if (= :call (first init)) (nth init 2) [])]
        (if (and (= :call (first init)) (< 0 (count as)) (zh-local? env (first as))
                 (= :if (first body)) (= :call (first (second body))) (= "vs.core/rt-same?" (second (second body))))
          (cond (and (= "vs.core/rt-conj-door" (second init)) (= 2 (count as))) [:call "conj" as]
                (and (= "vs.core/rt-assoc-door" (second init)) (= 3 (count as))) [:call "assoc!" as]
                :else nil)
          nil))
      nil)))
(defn- zh-map? "is core node x a loop local ZH bound to a transient of {} (or a let bound to one)" [env x]
  (if (= :local (first x)) (= :map (:zh (get env (second x)))) false))
(defn- zh-vec? "is core node x a loop local ZH bound to a transient of [] or of a vector of the stated kind" [env x]
  (if (= :local (first x)) (= :vec (:zh (get env (second x)))) false))
(defn- zh-persistent "the ZH local of a (clojure.core/persistent! v), else nil" [env init]
  (if (and (= :call (first init)) (= "clojure.core/persistent!" (second init)) (= 1 (count (nth init 2)))
           (zh-local? env (first (nth init 2))))
    (first (nth init 2))
    nil))

;; ── THE STR DOOR read back (§2.3) ────────────────────────────────────────────────────────────────────────────────
;; A program namespace's (str a b) is THE STR DOOR AT THE CALL (analyzer.vs sd-str-form): (let [r__sdN
;; (vs.core/rt-str2-door a b)] (if (vs.core/rt-same? r__sdN a) (vs.core/prog--str--2 a b) r__sdN)), its operands bound
;; first (a__sdN, b__sdN) unless both are symbols. The CIR is the str as written, as the ZH door's is the conj.
;; MEASURED before (pmt6, 2026-12-16): the scoreboard's str-concat, (count (str "k" i)), read [13 :any "count-receiver"]
(defn- sd-door
  "the as-written (str a b) of a str door, a [:let [[slot name type (rt-str2-door a b)]] (if (rt-same? …) …)], else nil"
  [n]
  (let [bs (second n)]
    (if (= 1 (count bs))
      (let [init (nth (first bs) 3) body (nth n 2)]
        (if (and (= :call (first init)) (= "vs.core/rt-str2-door" (second init)) (= 2 (count (nth init 2)))
                 (= :if (first body)) (= :call (first (second body))) (= "vs.core/rt-same?" (second (second body))))
          [:call "str" (nth init 2)]
          nil))
      nil)))
;; ── THE GET, NTH AND RESET DOORS read back (§2.3; U7 §2.8 (B)) ─────────────────────────────────────────────────
;; A program namespace's (get c k), (:k c), (nth v i) and (reset! a v) are doors at the call (analyzer.vs gd-get-form,
;; gd-nth-form, rd-reset-form): (let [r (vs.core/rt-<x>-door …)] (if (vs.core/rt-same? r c) (vs.core/prog--<x>--2 …) r)),
;; the operands bound first (c__gdN, k__gdN, a__rdN, v__rdN) unless they are plain. The CIR is the call as written, its
;; operands in place, as the str door's: the row bounds the door and its miss for the receiver's kind (vs.cost.axioms).
;; MEASURED before (pmt8 84d843e7bb4b9a9b, 2026-12-16): kw-lookup, map-get-int, record-field read [14 :any "no-axiom
;; vs.core/rt-get-door"], vec-nth [20 :any "no-axiom vs.core/rt-nth-door"], stored-record [7 :any "op do"]
(def ^:private doors   ;; [door fn, its argument count, the miss fn, the call as written]
  [["vs.core/rt-get-door" 3 "vs.core/prog--get--2" "get"] ["vs.core/rt-nth-door" 2 "vs.core/prog--nth--2" "nth"]
   ["vs.core/rt-reset-door" 2 "vs.core/prog--reset!--2" "reset!"]])
(defn- door
  "the as-written call of a door node n, [:let [[slot name type (door …)]] (if (rt-same? …) (miss …) r)], else nil (a
   get's door takes nil, its not-found, third: the two-argument get)"
  [n]
  (let [bs (second n)]
    (if (= 1 (count bs))
      (let [init (nth (first bs) 3) body (nth n 2)
            d (if (= :call (first init)) (v-some (fn [d] (when (= (nth d 0) (second init)) d)) doors) nil)
            as (if d (nth init 2) [])]
        (if (and d (= (nth d 1) (count as)) (= :if (first body)) (= :call (first (second body)))
                 (= "vs.core/rt-same?" (second (second body))) (= :call (first (nth body 2))) (= (nth d 2) (second (nth body 2))))
          (if (= 3 (count as))
            (if (= [:lit "null" nil] (nth as 2)) [:call (nth d 3) (v-take as 2)] nil)
            [:call (nth d 3) as])
          nil))
      nil)))
(defn- door-sub
  "x with each local bs binds read as its init, in place, through a call's arguments too: an operand's own operands are
   bound first as well (a record's (R. a b) is (R--vs-new vw--v--a vw--v--b), its fields bound before it)"
  [bs x]
  (case (first x)
    :local (let [b (v-some (fn [b] (when (= (nth b 0) (second x)) b)) bs)] (if b (door-sub bs (nth b 3)) x))
    :call [:call (second x) (v-map (fn [y] (door-sub bs y)) (nth x 2))]
    :vector [:vector (v-map (fn [y] (door-sub bs y)) (second x))]
    x))
(defn- unlet "n past every let that binds nothing" [n] (if (and (= :let (first n)) (= 0 (count (second n)))) (unlet (nth n 2)) n))
(defn- door-read
  "the as-written call of door node n, or of a let binding its operands first (every binder's name a door's: `__gd`,
   `__rd`) around one, each operand read in place; else nil"
  [n]
  (let [d (door n) bs (second n)]
    (cond (some? d) d
          (and (< 0 (count bs)) (v-every? (fn [b] (or (some? (s-find (nth b 1) "__gd")) (some? (s-find (nth b 1) "__rd")))) bs))
          (let [d2 (door (unlet (nth n 2)))] (if d2 [:call (nth d2 1) (v-map (fn [x] (door-sub bs x)) (nth d2 2))] nil))
          :else nil)))
(defn- new-type
  "the record type q whose constructor core node x calls, (R. a b) as [:call \"<q>--vs-new\" [a b]] (door-sub), when
   the analyzer noted q (note-record-type!) and x passes each of its fields; else nil"
  [x]
  (if (and (= :call (first x)) (string? (second x)) (< 8 (count (second x)))
           (= "--vs-new" (subs (second x) (- (count (second x)) 8))))
    (let [q (subs (second x) 0 (- (count (second x)) 8))]
      (if (= (count (get @record-types q [])) (count (nth x 2))) (if (< 0 (count (nth x 2))) q nil) nil))
    nil))
(defn- kind-of
  "the domain kind of core node x (§2.8 (B)): a local's stated :dom; (deref a) of an atom-kind local, its content's
   (\"atom/map\" -> \"map\"); a vector literal \"vector\", a map literal \"map\" (analyzer lu-literal-form:
   vs.core/rt-kvmap-own) and a record's constructor \"record/<q>\" (new-type); else nil"
  [env x]
  (case (first x)
    :local (:dom (get env (second x)))
    :vector "vector"
    :call (cond (and (= "deref" (second x)) (= 1 (count (nth x 2))))
                (let [kd (kind-of env (first (nth x 2)))] (if (and (string? kd) (s-starts? kd "atom/")) (subs kd 5) nil))
                (= "vs.core/rt-kvmap-own" (second x)) "map"
                (some? (new-type x)) (str "record/" (new-type x))
                :else nil)
    nil))
(defn- dom-ok?
  "true when each argument of xs a domain cd names, [[\"$j\" kind] …] (nil or []: none), is of that kind by kind-of"
  [env cd xs]
  (v-every? (fn [d] (let [j (s-long (subs (nth d 0) 1))]
                      (and (< j (count xs)) (= (nth d 1) (kind-of env (nth xs j))))))
            (if (nil? cd) [] cd)))
(def ^:private dom-fns {"get" 2 "nth" 2 "deref" 1 "reset!" 2 "aget" 2 "aset" 3})   ;; as written -> its argument count
(defn- kw-lit?
  "is core node x a keyword literal whose printed form is at most 62 B (analyzer cost-core: [:lit \"kw\" length]), so
   that its text fits THE KEYWORD'S KEY MEMO (program_runtime.vs kkl_slot: a text past 62 B is minted at each use) and
   the get door's keyword arm (pm_get_door: 2,000 B)"
  [x]
  (and (= :lit (first x)) (= "kw" (second x)) (integer? (nth x 2)) (<= (nth x 2) 62)))
(defn- i32-lit? [x] (and (= :lit (first x)) (= "int" (second x)) (integer? (nth x 2)) (<= -2147483648 (nth x 2) 2147483647)))
(defn- int-key?
  "is core node x an integer that fits 32 bits, which the get door's integer arm takes (program_runtime.vs pm_get_door,
   ksw_iv: a raw scalar or an INT32 box): a literal, or a rem by a nonzero literal of at most 2^31"
  [x]
  (or (i32-lit? x)
      (and (= :call (first x)) (= "vs.core/num-rem" (second x)) (= 2 (count (nth x 2)))
           (let [y (nth (nth x 2) 1)] (and (= :lit (first y)) (= "int" (second y)) (integer? (nth y 2)) (not= 0 (nth y 2)) (<= -2147483648 (nth y 2) 2147483648))))))
(defn- field-of?
  "is keyword literal core node x ([:lit \"kw\" length text], analyzer cost-core) one of the declared fields of record
   kind kd (\"record/<q>\", note-record-type!): the kernel door's record arm reads it in place (pm_get_door)"
  [kd x]
  (and (s-starts? kd "record/") (some? (v-some (fn [f] (= f (nth x 3 nil))) (get @record-types (subs kd 7) [])))))
(defn- dom-op
  "the axiom row's op for (f receiver …) over arguments xs on a receiver of kind kd (kind-of; nil: unknown), else nil. A
   get's key is a keyword literal (its row's :key :kw) or, of a map, an integer that fits 32 bits (:key :int, int-key?):
   any other key of a map is minted, and a Long past 2^53 or a Double interned for the run (program_runtime.vs:2926
   xnum_key, :4663 num_key, :3603 nintern), which no row bounds. A reset!'s value is of the atom's content kind kv
   (kind-of), so a later read of the atom in this body meets that kind"
  [f kd kv xs]
  (cond (or (nil? kd) (not= (count xs) (get dom-fns f))) nil
        (= f "get") (cond (kw-lit? (nth xs 1)) (cond (= kd "map") "get-map" (field-of? kd (nth xs 1)) "get-record" :else nil)
                          (and (= kd "map") (int-key? (nth xs 1))) "get-map"
                          :else nil)
        (= f "nth") (cond (= kd "vector") "nth-vector" (= kd "text") "nth-text" :else nil)
        (= f "deref") (if (s-starts? kd "atom/") "deref-atom" nil)
        (= f "reset!") (if (and (s-starts? kd "atom/") (= (subs kd 5) kv)) "reset-atom" nil)
        (= f "aget") (if (= kd "longs") "aget-longs" nil)
        (= f "aset") (if (= kd "longs") "aset-longs" nil)
        :else nil))

;; ── the type predicates and the text cursor (U7 §2.8, the vec-assoc and char-scan unit) ──────────────────────────
(def ^:private preds {"clojure.core/vector?" "vector?" "vs.core/rt-map?" "rt-map?"})   ;; as written -> its row's op
(def ^:private text-ops   ;; THE TEXT CURSOR's calls on its text (analyzer.vs tc-loop-site, tc-read) -> [op, argument count]
  {"vs.core/rt-text-ascii-base" ["text-ascii-base" 1] "vs.core/rt-text-count" ["count-text" 1]
   "vs.core/prog-h-text-miss!" ["text-miss" 2]})
(defn- ctv
  "the value, :true or :false, of core test x that a stated kind decides (tv's, on the typed core: a type predicate's
   row, vs.cost.axioms :true-of and :false-of), else nil"
  [env x]
  (case (first x)
    :lit (cond (= "true" (second x)) :true (= "false" (second x)) :false :else nil)
    :if (let [t (ctv env (nth x 1))] (cond (= t :true) (ctv env (nth x 2)) (= t :false) (ctv env (nth x 3)) :else nil))
    :call (let [r (get axioms/rows [(get preds (second x)) ["any"]])
                y (if (= 1 (count (nth x 2))) (kind-of env (first (nth x 2))) nil)]
            (cond (or (nil? r) (nil? y)) nil
                  (in? (or (:true-of r) []) y) :true
                  (in? (or (:false-of r) []) y) :false
                  :else nil))
    nil))
(defn- num-or-char?
  "can core node x answer only a number or a char, never a deftype instance, whose = runs its own equiv
   (program_runtime.vs:28240 fa5eq: jdt_p, the jequiv hook): an int or char literal; a local unit 1 types :long or
   :double; a num op (num-ops: long, int? and u8 among them) or rt-ch-code; a text's nth; prog-h-text-miss!, which
   never returns; a let whose body is one; an if each arm of which it runs (ctv) is one"
  [env x]
  (case (first x)
    :lit (in? ["int" "char"] (second x))
    :local (num-type? (nth x 3))
    :let (num-or-char? env (nth x 2))
    :if (let [t (ctv env (nth x 1))]
          (cond (= t :true) (num-or-char? env (nth x 2))
                (= t :false) (num-or-char? env (nth x 3))
                :else (and (num-or-char? env (nth x 2)) (num-or-char? env (nth x 3)))))
    :call (or (m-has? num-ops (second x)) (= "vs.core/prog-h-text-miss!" (second x)) (= "vs.core/rt-ch-code" (second x))
              (and (= "nth" (second x)) (= 2 (count (nth x 2))) (= "text" (kind-of env (first (nth x 2))))))
    false))

;; ── THE INLINED CLOSURE read back (§2.8 (B), closure-call) ──────────────────────────────────────────────────────
;; A call of a let-bound fn literal (analyzer cost-core :lcall) is inlined by the kernel's IR pass where it admits the
;; literal (src/vs/kernel/wasm/program_runtime.vs il_lfok: one fixed arity of at most 8 params, a body $il_size admits,
;; 64 IR nodes; il_call: its params let-bound to the arguments in order, around a copy of the body, its own slots
;; renumbered, its captures left as they are; no call inside a copy is inlined again, $sub). The walk reads the call as
;; that let, only where the kernel takes it: one arity, at most 8 params, a body of at most 32 core nodes (IR nodes are
;; at most twice the core's: a binding's binder and a call's IRSymRef are no core node, and each has one), no recur or
;; self call in the body (the kernel refuses a recur at its top), not inside another inlined body (env -4), and only when no
;; argument reads a param's slot and the body reads each param's slot under the param's own name. Anything else is the
;; call through the fn value (apply-value), which no row bounds: :any.
(defn- core-size "the core nodes of x: every vector headed by a keyword, nested" [x]
  (if (vector? x)
    (let [n (count x)]
      (loop [k 0 t (if (keyword? (first x)) 1 0)] (if (< k n) (recur (inc k) (+ t (core-size (nth x k)))) t)))
    0))
(defn- self-ref? "does core node x hold a :recur or a :self, which an inlined copy would point at its caller" [x]
  (if (vector? x)
    (if (or (= :recur (first x)) (= :self (first x)))
      true
      (let [n (count x)] (loop [k 0] (cond (>= k n) false (self-ref? (nth x k)) true :else (recur (inc k))))))
    false))
(defn- slot-clash?
  "does core node x read a slot of ps ([[slot name nil] …]) under another name than the param's, or at all (any? true)"
  [x ps any?]
  (if (vector? x)
    (if (and (= :local (first x)) (< 2 (count x)))
      (let [p (v-some (fn [p] (when (= (nth p 0) (second x)) p)) ps)]
        (if (nil? p) false (or any? (not= (nth p 1) (nth x 2)))))
      (let [n (count x)] (loop [k 0] (cond (>= k n) false (slot-clash? (nth x k) ps any?) true :else (recur (inc k))))))
    false))

(defn- text-node?
  "is core node x a text as the walk reads it: a string literal, a local bound to one (:text in its env entry), a str
   door or str as written (the door answers a text, its miss prog--str--2 one), or a let whose body is one. A local
   unit 1 types :string is not one: a deferred text takes prog--str--2's materialising arm, which no row bounds"
  [env x]
  (case (first x)
    :lit (= "string" (second x))
    :local (true? (:text (get env (second x))))
    :let (or (some? (sd-door x)) (text-node? env (nth x 2)))
    :call (= "str" (second x))
    false))

(defn- vec-exit?
  "true when every value the typed core node n can answer is a vector, a call of the definition q itself counted as
   one: by induction on the calls that return, the definition then answers a vector at each (a call that never returns
   answers nothing). cir-of reads a self call's result as a conj or count receiver by it. MEASURED before (2026-12-16,
   pmt4 and pmt5 alike): (defn build [n] (if (< n 1) [] (conj (build (dec n)) n))) read `cost none :any 6`
   (conj-receiver), where its recursion is what gives no bound. MEASURED after (2026-12-16, #19's pair
   a0388bd686e1352b, this file's cir-of as program code): its conj reads [:op \"conj\" [\"any\" \"any\"] [:call build …] …]
   and the none moves to the next missing row, `cost none :no-axiom 8`: (dec n) as the call's argument, rep \"box\""
  [q n]
  (case (first n)
    :vector true
    :local (vec-type? (nth n 3))
    :if (and (vec-exit? q (nth n 2)) (vec-exit? q (nth n 3)))
    (:let :loop) (vec-exit? q (nth n 2))
    (:recur :self) true
    :call (cond (= (nth n 1) q) true
                (and (= (nth n 1) "conj") (= 2 (count (nth n 2)))) (vec-exit? q (nth (nth n 2) 0))
                :else false)
    false))

;; THE SUM SITE READ BACK (U7 §2.8, the walks unit). The analyzer's stage-less + sum asks core first:
;;   (let [g COLL] (let [r (vs.core/prog-h-c9-vsum ACC g)] (if (identical? r :vs.fold/rerun) REST r)))
;; the spine's (analyzer.vs sc-fold-ask over sc-loop-site: g is NAME__scv, REST the vector, kernel-list and seq arms of
;; the loop as written) and C9's (f6-c9-emit: (let [i ACC b COLL] …) as i--vs-c9 b--vs-c9 rs--vs-c9, or (let [b COLL] …)
;; with ACC 0; REST prog-h-c9-site-e, then F1's loop or the reduce as written). It is read as ONE op over [COLL ACC],
;; sum-<kind>, whose row bounds every arm for its kind (vs.cost.axioms sum-vector, sum-list) — where REST is the
;; analyzer's own: calls of sum-heads alone, locals, literals, its own fn and loops, and a var's value only under C9's
;; guard (var?), which reads + and reduce where the site was written
(def ^:private sum-heads
  {"clojure.core/vector?" 1 "vs.core/char-count" 1 "vs.core/num-lt" 1 "vs.core/num-gt" 1 "vs.core/num-inc" 1
   "vs.core/num-add" 1 "vs.core/num-sub" 1 "vs.core/num-mul" 1 "vs.core/num-shl" 1 "vs.core/num-int?" 1
   "vs.core/num-long" 1 "clojure.core/nth" 1 "vs.core/rt-kroot?" 1 "vs.core/rt-klist?" 1 "vs.core/rt-lix" 1
   "vs.core/rt-seqkind" 1 "vs.core/rt-seqat" 1 "clojure.core/seq" 1 "clojure.core/next" 1 "clojure.core/first" 1
   "next" 1 "first" 1 "clojure.core/identical?" 1 "vs.core/prog-h-c9-site-e" 1 "vs.core/prog-h-fold-deopt!" 1
   "vs.core/prog-h-c9-loop-src?" 1 "vs.core/rt-indexed?" 1 "vs.core/rt-nth-door" 1 "vs.core/rt-same?" 1
   "vs.core/prog--nth--2" 1 "vs.core/rt-range-parts" 1 "clojure.core/reduce" 1 "reduce" 1})

(defn- sum-rest-ok? [x var?]
  (let [ok (fn [y] (sum-rest-ok? y var?))
        bind-ok (fn [b] (sum-rest-ok? (nth b 3) var?))]
    (case (first x)
      :local true
      :lit true
      :other (and var? (= "var" (second x)))
      :call (and (m-has? sum-heads (second x)) (v-every? ok (nth x 2)))
      :let (and (v-every? bind-ok (second x)) (ok (nth x 2)))
      :loop (and (v-every? bind-ok (second x)) (ok (nth x 2)))
      :if (and (ok (nth x 1)) (ok (nth x 2)) (ok (nth x 3)))
      :recur (v-every? ok (second x))
      :vector (v-every? ok (second x))
      :fn (ok (nth x 2))
      false)))

(defn- local-of? [x slot] (and (= :local (first x)) (= slot (second x))))

(defn- sum-site
  "[COLL ACC] of core node n, a let, when it is such a site; else nil"
  [n var?]
  (let [bs (second n)
        b (nth n 2)
        cb (if (and (= :let (first b)) (= 1 (count (second b)))) (first (second b)) nil)
        call (if (nil? cb) nil (nth cb 3))
        xs (if (and (some? call) (= :call (first call)) (= "vs.core/prog-h-c9-vsum" (second call)) (= 2 (count (nth call 2))))
             (nth call 2)
             nil)
        g (if (and (some? xs) (= :local (first (second xs)))) (second (second xs)) nil)
        gb (if (nil? g) nil (v-some (fn [x] (when (= g (first x)) x)) bs))
        a (if (nil? gb) nil (first xs))
        ab (if (and (some? a) (= :local (first a))) (v-some (fn [x] (when (= (second a) (first x)) x)) bs) nil)
        t (if (nil? gb) nil (nth b 2))]
    (when (and (some? t)
               (or (s-ends? (nth gb 1) "__scv") (= "b--vs-c9" (nth gb 1)))
               (or (nil? ab) (= "i--vs-c9" (nth ab 1)))
               (= (count bs) (if (some? ab) 2 1))
               (= :if (first t)) (local-of? (nth t 3) (first cb))
               (let [c (nth t 1)]
                 (and (= :call (first c)) (= "clojure.core/identical?" (second c)) (= 2 (count (nth c 2)))
                      (local-of? (first (nth c 2)) (first cb)) (= ":vs.fold/rerun" (nth (second (nth c 2)) 3 nil))))
               (sum-rest-ok? (nth t 2) var?))
      [(nth gb 3) (if (some? ab) (nth ab 3) a)])))

;; C9'S GUARD (analyzer.vs zh-guard): each core head's var checked against its value captured at load, (identical?
;; (deref (var h)) h-at-load), chained by (if c1 c2 false). Its fast arm is the site; the other arm is the form as
;; written through the vars, which runs only after a core fn is redefined. A certificate is of the definitions as
;; loaded, as a callee's bound is (R5), so a guarded sum site is read as its fast arm
;; rt-var-of's name, cut from a constant that names no row (a trailing space, as analyzer.vs num-incx-name is): the bare
;; text "vs.core/rt-var-of" keys rt-var-of's closure row, and THE LINK's rule (3) writes the row's closure cid for it.
;; MEASURED before (2026-12-18 2:09 PM ET, landing #29's link 1b7c0efbdd201d03): invoke/d1 had an arm for rt-var-of,
;; the core's walk reached the mint through it (O 3371 … invoke/d1 → rt-var-of → clo0 → clo-new) and read
;; `E 1620 56402 33662305 0`, reason 2, and the land refused the pair
(def ^:private var-of-name (subs "vs.core/rt-var-of " 0 17))
(defn- guard-test? [t]
  (case (first t)
    :if (and (guard-test? (nth t 1)) (guard-test? (nth t 2)) (= :lit (first (nth t 3))) (= "false" (second (nth t 3))))
    :call (and (= "clojure.core/identical?" (second t)) (= 2 (count (nth t 2)))
               (let [x (first (nth t 2))]
                 (and (= :call (first x)) (= "clojure.core/deref" (second x)) (= 1 (count (nth x 2)))
                      (= :call (first (first (nth x 2)))) (= var-of-name (second (first (nth x 2))))))
               (= :other (first (second (nth t 2)))) (= "var" (second (second (nth t 2)))))
    false))

(defn- arg-kind
  "the kind of core node x where a multimethod's call takes it (THE MULTIMETHOD CALL): kind-of's; a let-bound local's,
   where its init is a vector or map literal (:lk, cir-walk :let: what vs.cost.check's kind reads of a let's name); an
   if's, where both arms are of one kind; else nil"
  [env x]
  (case (first x)
    :local (let [e (get env (second x))] (if (some? (:dom e)) (:dom e) (:lk e)))
    :if (let [a (arg-kind env (nth x 2)) b (arg-kind env (nth x 3))] (if (and (some? a) (= a b)) a nil))
    (kind-of env x)))
(defn- cir-walk
  "[cir-node next-index] for core node n at index i; raw?: the position is consumed; env: slot -> {:name :type :raw}"
  [st env n i raw?]
  (let [k (first n)
        leaf (fn [x] [x (inc i)])
        args (fn [xs j raw2?] (reduce (fn [[out j] x] (let [[c j2] (cir-walk st env x j raw2?)] [(conj out c) j2])) [[] j] xs))
        vecish? (fn [x] (case (first x)
                          :local (let [e (get env (second x))] (or (= :vec (:zh e)) (vec-type? (:type e))))
                          :vector (= 0 (count (second x)))
                          :call (or (= (second x) "conj") (= (second x) (subs "vs.core/rt-supersede " 0 20))
                                    (and (true? (::self-vec @st)) (= (second x) (::self-name @st))))   ;; vec-exit?
                          :self (true? (::self-vec @st))
                          false))
        rep-of (fn [x] (case (first x)
                         :local (let [e (get env (second x))]
                                  (cond (non-num-type? (:type e)) "any" (:raw e) "raw" (num-type? (:type e)) "box" :else "any"))
                         :lit (if (= "int" (second x)) "box" "any")
                         :call (if (m-has? num-ops (second x)) "box" "any")
                         "any"))
        ;; a sum site's [COLL ACC] (sum-site): the op of COLL's stated kind, COLL first (the row's :of reads its first
        ;; argument), ACC by its representation; over any other COLL, :any
        sum-node (fn [ca]
                   (let [kd (kind-of env (nth ca 0))]
                     (if (or (= "vector" kd) (= "list" kd))
                       (let [[cs j] (args ca (inc i) false)] [(v-cat [i :op (str "sum-" kd) ["any" (rep-of (nth ca 1))]] cs) j])
                       [[i :any "sum of other than a vector or a list"] (inc i)])))]
    (case k
      ;; a local with no binder in scope is the definition itself as a value (the analyzer's slot -1): opaque, as a var
      ;; passed as a value is (:any "op var"). MEASURED 2026-12-15 on #16's corpus records: vs.jit-wasm/w5-ci? and
      ;; w5-soft-loop? pass themselves to w5-any-n?, cir-of wrote [n :var nil] and vs.cost.check refused :cir-order
      :local (let [e (get env (second n))]
               (if (nil? e)
                 (leaf [i :any (if (< (second n) 0) "self as a value" "a local the core does not bind")])
                 (leaf [i :var (:name e)])))
      ;; a keyword literal is its text (":a"), of the key class :kw a row's :key names (vs.cost.axioms get-map, map,
      ;; get-record): interned, nothing allocated, its text within the key memo (kw-lit?); a longer one is :other
      :lit (leaf [i :const (cond (= "int" (second n)) (nth n 2) (= "null" (second n)) nil (= "true" (second n)) :true
                                 (= "false" (second n)) :false (kw-lit? n) (if (string? (nth n 3 nil)) (nth n 3) :kw) :else :other)])
      :let (let [bs (second n)]
             (if (= 0 (count bs))
               (cir-walk st env (nth n 2) i raw?)
               (let [door (zh-door env n)
                     sd (sd-door n)
                     dr (if (or (some? door) (some? sd)) nil (door-read n))
                     pv (zh-persistent env (nth (first bs) 3))
                     sm (sum-site n false)]
                 (cond
                   (some? sm) (sum-node sm)                                   ;; a sum site: one op (sum-site)
                   (some? door) (cir-walk st env door i raw?)                 ;; ZH's write door: the conj as written
                   (some? sd) (cir-walk st env sd i raw?)                     ;; the str door: the str as written
                   (some? dr) (cir-walk st env dr i raw?)                     ;; a get, nth or reset! door: the call as written
                   ;; ZH's exit (let [v (persistent! v)] …): the name is the ZH local's, and no let node
                   (some? pv) (cir-walk st (assoc env (first (first bs)) (get env (second pv)))
                                        [:let (v-from (v-of bs) 1) (nth n 2)] i raw?)
                   :else
                   (let [[slot nm ty init] (first bs)
                         bn (bind-name! st nm)   ;; named before its init is walked: the CIR's pre-order
                         ;; THE HOIST (analyzer.vs h8-local): a core fn's value read once, before the loop, into NAME__h8
                         ;; — a load of its var, nothing allocated; a call of the local is :any, as any local's is
                         [ci j] (if (and (= :other (first init)) (= "var" (second init)) (s-ends? nm "__h8"))
                                  [[(inc i) :const :other] (+ i 2)]
                                  (cir-walk st env init (inc i) true))
                         raw (or (= :op (second ci)) (and (= :const (second ci)) (integer? (nth ci 2)))
                                 (and (= :var (second ci)) (:raw (v-some (fn [[_ e]] (when (= (:name e) (nth ci 2)) e)) env))))
                         en {:name bn :type ty :raw (and raw (not (non-num-type? ty))) :text (text-node? env init)
                             :fnb (if (and (= :fn (first init)) (= 3 (count init))) init nil)   ;; a fn literal, for :lcall
                             ;; a var's value (the definition it names) and a literal's kind, for THE MULTIMETHOD CALL
                             :var (if (and (= :const (second ci)) (string? (nth ci 2)) (s-starts? (nth ci 2) "#'")) (subs (nth ci 2) 2) nil)
                             :lk (if (and (= :op (second ci)) (in? ["vector" "map"] (nth ci 2))) (nth ci 2) nil)}
                         ;; a door's operand bound first (td-form's t__tdN) is the ZH local it names
                         env2 (assoc env slot (if (zh-local? env init) (assoc en :zh (:zh (get env (second init)))) en))
                         [cb j2] (cir-walk st env2 [:let (v-from (v-of bs) 1) (nth n 2)] j raw?)]
                     [[i :let bn ci cb] j2])))))
      :loop (let [bs (v-of (second n))
                  bs2 (v-map2 (fn [b bn] (conj (v-of b) bn)) bs (v-map (fn [b] (bind-name! st (nth b 1))) bs))   ;; all named first: the CIR's pre-order
                  ;; a local ZH bound to (transient x) is walked as its seed x and marked :zh — :vec where x is [], :map where {} (§2.3)
                  [pairs env2 j] (reduce (fn [[ps e j] [slot nm ty init bn]]
                                           (let [zs (zh-seed init)
                                                 [ci j2] (cir-walk st e (if (nil? zs) init zs) j true)
                                                 raw (or (= :op (second ci)) (and (= :const (second ci)) (integer? (nth ci 2))))
                                                 en {:name bn :type ty :raw (and raw (nil? zs) (not (non-num-type? ty)))}]
                                             [(conj ps [bn ci])
                                              (assoc e slot (if (nil? zs) en (assoc en :zh (cond (= :vector (first zs)) :vec
                                                                                                    (empty-map? zs) :map
                                                                                                    (= "vector" (kind-of e zs)) :vec
                                                                                                    :else :seeded))))
                                              j2]))
                                         [[] env (inc i)] bs2)
                  [cb j2] (cir-walk st (assoc env2 -3 {:loop true}) (nth n 2) j true)]   ;; -3: a recur inside is the loop's
              [[i :loop pairs cb] j2])
      ;; C9's guard over a sum site, the other arm the form as written through the vars (guard-test?): the site
      :if (let [gs (if (and (guard-test? (nth n 1)) (= :let (first (nth n 2))) (= [:other "call"] (nth n 3)))
                     (sum-site (nth n 2) true)
                     nil)]
            (if (some? gs)
              (sum-node gs)
              (let [[ct j] (cir-walk st env (nth n 1) (inc i) true)
                    [c1 j2] (cir-walk st env (nth n 2) j raw?)
                    [c2 j3] (cir-walk st env (nth n 3) j2 raw?)]
                [[i :if ct c1 c2] j3])))
      ;; a recur outside every loop rebinds the definition's parameters: one with a stated kind takes an argument of it
      :recur (let [dp (if (nil? (get env -3)) (get @st ::dom-pos) nil)
                   bad (if (nil? dp) nil (v-some (fn [d] (when (not= (nth d 1) (kind-of env (nth (second n) (nth d 0)))) d)) dp))]
               (if (some? bad)
                 (leaf [i :any "dom recur"])
                 (let [[cs j] (args (second n) (inc i) true)] [(v-cat [i :recur] cs) j])))
      :self (if (dom-ok? env (v-map (fn [d] [(str "$" (nth d 0)) (nth d 1)]) (get @st ::dom-pos)) (second n))
              (let [[cs j] (args (second n) (inc i) false)] [(v-cat [i :call (::self-name @st)] cs) j])
              (leaf [i :any "dom self"]))
      ;; a vector literal of one to six items none of which is a temporary (a local or a literal): THE VECTOR LITERAL IN
      ;; ONE CALL where the frame has it (jit_wasm.vs w5-vlit-n), else vec_create and a vec_conj_off an item; its row is
      ;; by the items' reps, a raw number boxed for it ("raw"), any other passed as it is ("any")
      :vector (let [xs (second n) c (count xs)]
                (cond (= 0 c) (leaf [i :op "vector" []])
                      (and (<= c 6) (v-every? (fn [x] (or (= :local (first x)) (= :lit (first x)))) xs))
                      (let [[cs j] (args xs (inc i) false)]
                        [(v-cat [i :op "vector" (v-map (fn [x] (if (= "raw" (rep-of x)) "raw" "any")) xs)] cs) j])
                      :else (leaf [i :any "vector-items"])))
      ;; (do a … z): each form but the last a let of `_`, which nothing reads (§2.8 (B); analyzer cost-core :do)
      :do (let [fs (second n)]
            (cond (= 0 (count fs)) (leaf [i :const nil])
                  (= 1 (count fs)) (cir-walk st env (nth fs 0) i raw?)
                  :else (cir-walk st env [:let [[-2 "_" nil (nth fs 0)]] [:do (v-from fs 1)]] i raw?)))
      :fn (leaf [i :fn []])   ;; its making (R10); a let-bound one's body is walked where it is called (:lcall)
      ;; a let-bound fn literal's call, as the kernel inlines it (THE INLINED CLOSURE read back, above)
      :lcall (let [e (get env (second n)) fb (if (nil? e) nil (:fnb e)) as (nth n 2) ps (if (nil? fb) [] (second fb))]
               (cond
                 ;; a call of a parameter g, THE PARAMETER CALL: what g costs a call is @g, each resource's (a caller
                 ;; fills it from the definition it passes, vs.cost.check callee), and the call through a value its row
                 (and (some? e) (:param e)) (let [[cs j] (args as (inc i) false)] [(v-cat [i :call (str "@" (:name e))] cs) j])
                 ;; THE MULTIMETHOD CALL: a call of a let-bound var's value that is a multimethod with a bound
                 ;; (multi-prep!, multi-sig!) — (m x) as the analyzer writes it outside the vs. namespaces, (let
                 ;; [callee__v m] (callee__v x)) — over one argument that is a map by arg-kind: the callee m, whose
                 ;; bound is its methods' as noted and whose stated domain the checker holds the argument to (R5). Its
                 ;; bound is among this walk's callees only where multi-prep! put it (analyzer-certificate)
                 (and (some? e) (some? (:var e)) (= 1 (count as)) (some? (get @multis (:var e))) (some? (get (get @st ::sigs) (:var e)))
                      (= "map" (arg-kind env (nth as 0))))
                 (let [[cs j] (args as (inc i) false)] [(v-cat [i :call (:var e)] cs) j])
                 (or (nil? fb) (some? (get env -4)) (not= (count ps) (count as)) (< 8 (count ps)) (< 32 (core-size (nth fb 2))) (self-ref? (nth fb 2))
                       (slot-clash? (nth fb 2) ps false) (slot-clash? as ps true))
                 (leaf [i :any "lcall"])
                 :else (cir-walk st (assoc env -4 {:inline true}) [:let (v-map2 (fn [p a] [(nth p 0) (nth p 1) nil a]) ps as) (nth fb 2)] i raw?)))
      ;; a var's value as written (analyzer cost-core [:other "var" q]): the var's root read, nothing allocated; a constant
      ;; "#'q", whose bounds a callee's parameter call takes (@j, vs.cost.check callee) when q is a definition with them
      :other (if (and (= "var" (second n)) (string? (nth n 2 nil))) (leaf [i :const (str "#'" (nth n 2))]) (leaf [i :any (str "op " (second n))]))
      ;; a map literal of constants only (analyzer cost-core [:map keys vals]; lu-literal-form answers nil for it, so
      ;; the emitter builds it where it is evaluated: jit_wasm.vs w5-emit-map, wuni-emit-map), of one to three pairs,
      ;; each key a keyword literal kw-lit? admits and each value a literal: the op "map" with every rep "const", a
      ;; map by kind (vs.cost.check kind). Its rows are not in vs.cost.axioms yet (U7 §2.8, 2026-12-18): :no-axiom
      :map (let [ks (nth n 1) vs (nth n 2) c (count ks)]
             (if (and (<= 1 c) (<= c 3) (= c (count vs)) (v-every? (fn [x] (kw-lit? x)) ks) (v-every? (fn [x] (= :lit (first x))) vs))
               (let [[cs j] (args (v-mapcat (fn [j] [(nth ks j) (nth vs j)]) (v-range c)) (inc i) false)]
                 [(v-cat [i :op "map" (v-fill (* 2 c) "const")] cs) j])
               (leaf [i :any "op map"])))
      :call (let [f (second n) xs (nth n 2) op (get num-ops f)]
              ;; never the bare "vs.core/rt-supersede": an override row's name as a constant keys its closure row in the
              ;; core's link (analyzer.vs ty-redef-name's note, base 697bfb3208f)
              (cond
                (= f (subs "vs.core/rt-supersede " 0 20)) (if (= 2 (count xs)) (cir-walk st env (second xs) i raw?) (leaf [i :any "supersede"]))
                ;; a program namespace's number literal (analyzer num-literal-node): a float token is (rt-dbl-bits hi lo),
                ;; the double constant cir-walk writes :other; an integer past i32 (rt-lng-bits hi lo), its value.
                ;; MEASURED before (pmt4, 2026-12-16): the scoreboard's double-add read `cost none :any 3`, [3 :any
                ;; "no-axiom vs.core/rt-dbl-bits"] for its 0.0, so its ^:balanced was refused `any` (task #56)
                (= f "vs.core/rt-dbl-bits") (leaf [i :const :other])
                (= f "vs.core/rt-lng-bits")
                (if (and (= 2 (count xs)) (= :lit (first (first xs))) (= :lit (first (second xs))))
                  (leaf [i :const (vs.core/rt-lng-bits (nth (first xs) 2) (nth (second xs) 2))])
                  (leaf [i :any "lng-bits"]))
                ;; ZH's exit (persistent! v) and a conj! on its local without the door: the local, and conj (above)
                (and (= f "clojure.core/persistent!") (= 1 (count xs)) (zh-local? env (first xs))) (cir-walk st env (first xs) i raw?)
                (and (= f "clojure.core/conj!") (= 2 (count xs)) (zh-local? env (first xs))) (cir-walk st env [:call "conj" xs] i raw?)
                (some? op)
                (if (v-some (fn [x] (and (= :local (first x)) (non-num-type? (:type (get env (second x)))))) xs)
                  (leaf [i :any (str "op " op " on a non-number")])
                  (let [[cs j] (args xs (inc i) raw?)]
                    [(v-cat [i :op op (v-fill (count xs) (if raw? "raw" "box"))] cs) j]))
                (and (= f "conj") (= 2 (count xs)))
                (if (vecish? (first xs))
                  (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "conj" ["any" (rep-of (second xs))]] cs) j])
                  (leaf [i :any "conj-receiver"]))
                ;; (identical? a b): one word compared, no receiver to dispatch on, so every operand but a number in
                ;; flight (the call would box it) takes the row. MEASURED before (pmt6, 2026-12-16): the scoreboard's
                ;; kw-eq, (= k :a) as the analyzer writes it, read [12 :any "no-axiom clojure.core/identical?"]
                (and (= f "clojure.core/identical?") (= 2 (count xs)))
                (if (or (= "raw" (rep-of (first xs))) (= "raw" (rep-of (second xs))))
                  (leaf [i :any "identical? of a raw number"])
                  (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "identical?" ["any" "any"]] cs) j]))
                ;; the str door as written (sd-door): a text and a number in flight, the case the board's str-concat
                ;; runs; any other pair takes prog--str--2's other arms (a value's rendering), which no row bounds
                (and (= f "str") (= 2 (count xs)))
                (if (and (text-node? env (first xs)) (= "raw" (rep-of (second xs))))
                  (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "str" ["any" "raw"]] cs) j])
                  (leaf [i :any "str of other than a text and a raw number"]))
                ;; the empty map literal, and the write ZH's map door runs (zh-door). MEASURED before (pmt6, 2026-12-16,
                ;; u7 mp): the scoreboard's map-assoc read [3 :any "no-axiom clojure.core/transient"], its door's three
                ;; no-axiom calls, persistent! and [27 :any "count-receiver"]; (defn e0 [] {}) read [1 :any "no-axiom
                ;; vs.core/rt-kvmap-own"]
                (empty-map? n) (leaf [i :op "map" []])
                ;; a map literal of one to three pairs, each key a keyword literal kw-lit? admits and no value a temporary:
                ;; THE ARGUMENT LITERAL (program_runtime.vs rk_kvlit) where the frame has it, else rk_kvmapown over the
                ;; vector of its items; its row is by the items' reps, the keys :kw (the row's :key at 0, 2 and 4)
                (and (= f "vs.core/rt-kvmap-own") (= 1 (count xs)) (= :vector (first (first xs))))
                (let [ys (second (first xs)) c (count ys)]
                  (if (and (<= 2 c) (<= c 6) (= 0 (rem c 2))
                           (v-every? (fn [j] (if (= 0 (rem j 2)) (kw-lit? (nth ys j)) (or (= :local (first (nth ys j))) (= :lit (first (nth ys j))))))
                                     (v-range c)))
                    (let [[cs j] (args ys (inc i) false)]
                      [(v-cat [i :op "map" (v-map (fn [x] (if (= "raw" (rep-of x)) "raw" "any")) ys)] cs) j])
                    (leaf [i :any "map-items"])))
                ;; a record's constructor as written, (R. a b) as (R--vs-new a b) (door-sub), of a type the analyzer
                ;; noted (new-type) and no field a temporary (a local or a literal): its row is by the fields' reps, a raw
                ;; number boxed for it ("raw"), any other passed as it is ("any"), after the type's name, an operand
                ;; the checker reads the kind from ("record/<q>", vs.cost.check kind)
                (some? (new-type n))
                (if (v-every? (fn [x] (or (= :local (first x)) (= :lit (first x)))) xs)
                  (let [[cs j] (args xs (+ i 2) false)]
                    [(v-cat (v-cat [i :op "record" (v-cat ["any"] (v-map (fn [x] (if (= "raw" (rep-of x)) "raw" "any")) xs))]
                                   [[(inc i) :const (new-type n)]])
                            cs) j])
                  (leaf [i :any "record-fields"]))
                (and (= f "assoc!") (= 3 (count xs)))
                (cond (zh-map? env (first xs))
                      (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "assoc!" ["any" (rep-of (second xs)) (rep-of (nth xs 2))]] cs) j])
                      ;; the write door on a vector's builder (U7 §2.8): vec-assoc's (assoc v k x), ZH's transient twin
                      (zh-vec? env (first xs))
                      (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "assoc!-vector" ["any" (rep-of (second xs)) (rep-of (nth xs 2))]] cs) j])
                      :else (leaf [i :any "assoc!-receiver"]))
                ;; a type predicate: its row decides it where its receiver's kind is stated (tv, ctv)
                (and (m-has? preds f) (= 1 (count xs)))
                (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op (get preds f) ["any"]] cs) j])
                ;; THE TEXT CURSOR on a text of the stated kind: its base, its count, its miss (text-ops)
                (and (m-has? text-ops f) (< 0 (count xs)) (= (count xs) (nth (get text-ops f) 1)) (= "text" (kind-of env (first xs))))
                (let [[cs j] (args xs (inc i) false)]
                  [(v-cat [i :op (nth (get text-ops f) 0) (v-cat ["any"] (v-map (fn [x] (rep-of x)) (v-from xs 1)))] cs) j])
                (and (= f "vs.core/rt-ch-code") (= 1 (count xs)))
                (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "ch-code" ["any"]] cs) j])
                ;; = over numbers and chars only (num-or-char?), the rung's compare in a consumed position
                (and (= f "vs.core/num-equals") (= 2 (count xs)))
                (if (and (num-or-char? env (first xs)) (num-or-char? env (second xs)))
                  (let [[cs j] (args xs (inc i) raw?)] [(v-cat [i :op "=" (v-fill 2 (if raw? "raw" "box"))] cs) j])
                  (leaf [i :any "= of other than numbers and chars"]))
                (and (= f "vs.core/char-count") (= 1 (count xs)))
                (cond (vecish? (first xs)) (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "count" ["any"]] cs) j])
                      (text-node? env (first xs)) (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "count-text" ["any"]] cs) j])
                      (zh-map? env (first xs)) (let [[cs j] (args xs (inc i) false)] [(v-cat [i :op "count-map" ["any"]] cs) j])
                      :else (leaf [i :any "count-receiver"]))
                ;; a get, nth, deref, reset!, aget or aset as written (a door read back, door-read): the row of the
                ;; receiver's kind, which kind-of reads from the stated domain; any other receiver is :any, never
                ;; assumed (§2.8 (B), the coordinator's condition 1). Operands in value position: the door takes handles
                (some? (get dom-fns f))
                (let [op (dom-op f (kind-of env (if (< 0 (count xs)) (first xs) [:lit "null" nil]))
                                 (if (< 1 (count xs)) (kind-of env (nth xs 1)) nil) xs)]
                  (if (nil? op)
                    (leaf [i :any (str "dom " f)])
                    (let [[cs j] (args xs (inc i) false)]
                      [(v-cat [i :op op (v-cat ["any"] (v-map (fn [x] (rep-of x)) (v-from xs 1)))] cs) j])))
                ;; a callee with a stated domain lends its bound only to arguments the caller's own domain proves of
                ;; that kind (the coordinator's condition 1): any other call of it is :any, never assumed
                (and (some? (s-index f "/" 0)) (not (s-starts? f "vs.core/")) (not (s-starts? f "clojure.core/")))
                (if (dom-ok? env (get (get (get @st ::sigs) f) "dom") xs)
                  (let [[cs j] (args xs (inc i) false)] [(v-cat [i :call f] cs) j])
                  (leaf [i :any (str "dom " f)]))
                :else (leaf [i :any (str "no-axiom " f)])))
      (leaf [i :any (str "core " k)]))))

(defn cir-of-in
  "cir-of under a stated domain dm, [[name kind] …] as `doms` gives it: each parameter it names carries its kind into
   the walk (kind-of), and a recur of the definition must keep it; sigs, the callees' sig-of entries, whose \"dom\"
   a call's arguments must meet (dom-ok?)"
  [core dm sigs]
  (let [[_ q params body] core
        st (atom {::self-name q ::self-vec (vec-exit? q body) ::sigs sigs})
        pnames (v-map (fn [p] (bind-name! st (nth p 1))) params)
        kd (fn [nm] (v-some (fn [d] (when (= (nth d 0) nm) (nth d 1))) dm))
        env (m-of (v-map2 (fn [[s nm ty] pn] [s {:name pn :type ty :raw false :dom (kd nm) :param true}]) params pnames))
        _ (swap! st (fn [m] (assoc m ::dom-pos (v-keep (fn [j] (let [k (kd (nth (nth params j) 1))] (when k [j k])))
                                                       (v-range (count params))))))
        [cb _] (cir-walk st env body 1 true)]   ;; the result position is consumed: the caller takes it raw where its rep is (§2.10 row 22)
    [0 :defn q pnames cb]))

(defn cir-of
  "the CIR (§2.3) of a typed core (above), its binders renamed apart where each binds (bind-name!): a name bound twice
   gets a '<k> suffix"
  [core]
  (cir-of-in core [] {}))

;; ── THE MULTIMETHOD CALL (U7 §2.8): a multimethod's bound, read back from its methods as the analyzer noted them.
;; The kernel's door (program_runtime.vs mfn_call) answers a call of one argument, a plain map, of a multimethod with a
;; reader keyword from this thread's method cache: the keyword read off the map, the method's entry, the method called.
;; Read back as a definition of one parameter x, a map by its stated domain: the door's op over x and the answer, the
;; answer one method's body with its parameter read as x. Which method runs is x's to say, so the bodies stand under
;; tests no kind decides ([:var x]) and R4 takes the dearest. A caller takes the bound as a callee's (R5): it holds for
;; the methods noted when the caller was compiled, as a callee's holds for the definition then loaded.
(defn- method-ok?
  "is fn core f ([:fn [[slot name nil]] body], analyzer cost-core) a method the read-back takes: one parameter, and no
   recur or self call in its body (self-ref?: a recur there rebinds the method's frame, which this CIR has none of)"
  [f]
  (and (vector? f) (= :fn (first f)) (= 3 (count f)) (= 1 (count (second f))) (not (self-ref? (nth f 2)))))

(defn- multi-cir
  "the CIR a call of the multimethod q is costed by; ms its methods [[dispatch fn-core] …], each method-ok?, one at
   least; sigs the session's callees: [0 :defn q [x] [1 :op \"call/multi\" [\"any\" \"any\"] [2 :var x] CHAIN]], CHAIN
   the last method's body, each one before it the then of an [:if [:var x] body REST]. The op is \"call/multi-box\"
   where a body may answer a number its module boxes as it returns (a local other than x, a constant no handle holds
   unboxed): a method is called through its fn value, which answers a handle"
  [q ms sigs]
  (let [st (atom {::self-name q ::self-vec false ::sigs sigs ::dom-pos [[0 "map"]]})
        x (bind-name! st "x")
        px {:name x :type nil :raw false :dom "map" :param true}
        n (count ms)
        ;; forward, in the CIR's pre-order: each method but the last under an :if at i, its test at i + 1, its body from
        ;; i + 2; the last from i. A body is an op's operand: in value position, a number it answers boxed
        fw (loop [k 0 i 3 acc []]
             (let [f (nth (nth ms k) 1)
                   last? (= k (dec n))
                   [mc j] (cir-walk st (assoc {} (nth (first (second f)) 0) px) (nth f 2) (if last? i (+ i 2)) false)]
               (if last? [acc mc] (recur (inc k) j (conj acc [i mc])))))
        heads (nth fw 0)
        chain (loop [k (dec (count heads)) tail (nth fw 1)]
                (if (< k 0)
                  tail
                  (recur (dec k) [(nth (nth heads k) 0) :if [(inc (nth (nth heads k) 0)) :var x] (nth (nth heads k) 1) tail])))
        box? (fn [r] (or (and (= :var (second r)) (not= x (nth r 2)))
                         (and (= :const (second r))
                              (or (= :other (nth r 2)) (and (integer? (nth r 2)) (or (< (nth r 2) -1024) (< 65535 (nth r 2))))))))]
    [0 :defn q [x] [1 :op (if (v-some box? (results chain)) "call/multi-box" "call/multi") ["any" "any"] [2 :var x] chain]]))

(defn- multi-sig!
  "computes and keeps (multis, :sig) the bound of the multimethod q, where it has none yet and the door's cached
   answer is what a call of it runs: a reader keyword the door's probe takes (2,000 B, program_runtime.vs mm_kwget),
   one to sixteen methods, each of a keyword-literal dispatch value other than :default (the exact arm alone fills the
   cache, mfn_door) and each method-ok?. Its certificate under the domain x a map, as sig-of reads one: the bounds,
   the kept form and the domain $0 map. No bound (a method with none), no :sig; -> nil"
  [q callees]
  (let [e (get @multis q) ms (v-of (:ms e)) kw (:kw e)]
    (when (and (some? e) (nil? (:sig e)) (vector? kw) (integer? (nth kw 0)) (<= (nth kw 0) 2000)
               (< 0 (count ms)) (<= (count ms) 16)
               (v-every? (fn [m] (and (string? (nth m 0)) (not= ":default" (nth m 0)) (method-ok? (nth m 1)))) ms))
      (let [sg (try (let [cir (multi-cir q ms callees)]
                      (sig-of-cert (parse-cert (certificate cir {:callees callees :claims [] :dom [[(nth (nth cir 3) 0) "map"]]}) cir)))
                    (catch :default _ nil))]
        (swap! multis (fn [m] (assoc m q (assoc (get m q) :sig sg))))))
    nil))

(defn- multi-names "acc and the name of each var read as a value ([:other \"var\" q]) in core node x, nested" [acc x]
  (if (vector? x)
    (if (and (= :other (first x)) (= "var" (nth x 1 nil)) (string? (nth x 2 nil)))
      (conj acc (nth x 2))
      (let [n (count x)] (loop [k 0 a acc] (if (< k n) (recur (inc k) (multi-names a (nth x k))) a))))
    acc))

(defn- multi-prep!
  "before a definition's walk: the bound of each multimethod its core reads as a value (multi-sig!), and the callees the
   walk and the certificate take — sigs, and each such multimethod's bound under its name. A name sigs already holds (a
   definition certified under it since) keeps its own. With no multimethod noted, sigs as it is"
  [core sigs]
  (if (or (nil? core) (= 0 (count @multis)))
    sigs
    (reduce (fn [m q] (if (m-has? m q)
                        m
                        (do (multi-sig! q m)
                            (let [sg (:sig (get @multis q))] (if (some? sg) (assoc m q sg) m)))))
            sigs (v-distinct (multi-names [] core)))))

(defn dom-text
  "a stated domain as a claim reads it (the coordinator's condition 4): \" for m a map\", \" for m a map and a an
   atom/vector\", \"\" for none"
  [dm]
  (if (= 0 (count dm))
    ""
    (str " for " (v-join " and " (v-map (fn [d] (str (nth d 0) (if (s-starts? (nth d 1) "atom") " an " " a ") (nth d 1))) dm)))))

(defn- def-cert
  "def-certificate!'s work: [text c], c the certificate parsed (parse-cert, with the CIR it was written from); dm the
   stated domain (doms), [] for none"
  [qualified cir claims callee-sigs dm]
  (let [text (certificate cir {:callees callee-sigs :claims claims :dom dm})
        c (parse-cert text cir)
        cls (v-of claims)
        n (count cls)]
    (loop [i 0]
      (when (< i n)
        (let [cl (nth cls i) u (unproved c cl)]
          (when u
            (let [w (nth u 0) nd (nth u 1)]
              (throw (ex-info (str "vs.cost: " qualified " does not prove its claim " (name (first cl)) (dom-text dm) ": " (name w))
                              {:vs.cost/refused (let [r {:def qualified :claim (if (= 1 (count cl)) (first cl) cl) :why w :node nd}]
                                                  (if (= 0 (count dm)) r (assoc r :dom dm)))}))))
          (recur (inc i)))))
    [text c]))

(defn def-certificate!
  "the certificate of the definition `qualified` (its CIR, the claims its name declares, its callees' bounds).
   A definition with no claim is never refused: with no bound it gets a `cost none` certificate. A declared claim
   the certificate does not prove throws {:vs.cost/refused {:def q :claim c :why w :node n}}, w one of :no-bound
   :exceeds :recursion :any, c the claim's keyword (a claim with a form: [keyword form])"
  [qualified cir claims callee-sigs]
  (nth (def-cert qualified cir claims callee-sigs []) 0))

;; ── the analyzer's entry (§2.2): vs.analyzer/cost-def-cert calls this for a definition whose name, defn meta form
;; or ns attr map carries a cost key; the texts are those metadata FORMS as written (unevaluated, a bound still quoted)
(def ^:private session-sigs (atom {}))   ;; qualified -> its sig-of: the callees of the session's later definitions
(defn- meta-map [f]   ;; a metadata form as read: a map, a keyword, or a defn's (clojure.core/merge m …) of maps
  (cond (map? f) f
        (keyword? f) {f true}
        (seq? f) (reduce (fn [a x] (if (map? x) (m-merge a x) a)) {} (v-from (v-of f) 1))
        :else {}))
(defn analyzer-certificate
  "the certificate of a definition the analyzer is compiling (core: its typed core, nil for a shape cir-of does not
   take), or nil when it declares no claim and its ns does not ask for certificates; throws the refusal (§2.2)"
  [qualified core name-meta-text defn-meta-text ns-meta-text]
  (let [rd (fn [t] (when t (read-string t)))
        nm (meta-map (rd ns-meta-text))
        ns-claims (m-of (v-map (fn [k] [k true]) (v-filter (fn [k] (keyword? k)) (get nm :vs.cost/claims))))
        m (m-merge (m-merge ns-claims (meta-map (rd name-meta-text))) (meta-map (rd defn-meta-text)))
        cls (claims nil m)]
    (when (or (< 0 (count cls)) (true? (get nm :vs.cost/certs)))
      ;; the stated domain (§2.8 (B)) names the definition's parameters; a definition with no typed core has none
      ;; (its record kinds resolved in the definition's namespace, the text of qualified before its first /)
      (let [dm (if core (doms m (v-map (fn [p] (nth p 1)) (nth core 2)) (subs qualified 0 (or (s-find qualified "/") 0))) [])
            sigs (multi-prep! core @session-sigs)   ;; and the bound of each multimethod the core reads (THE MULTIMETHOD CALL)
            cir (if core (cir-of-in core dm sigs) [0 :defn qualified [] [1 :any "no typed core"]])
            tc (def-cert qualified cir cls sigs dm)
            sg (sig-of-cert (nth tc 1))]
        (when sg (swap! session-sigs (fn [m] (assoc m qualified sg))))
        (nth tc 0)))))

(defn record-certificate
  "§3 step 6: the certificate a record carries — every definition the minting session compiles, claimed or not, with
   no claim lines (a record's claims are its source's, read by gate 22 from the `cost claim` lines a claimed definition
   writes). Never throws: a definition the inference cannot take answers nil, writes no `cost` line, and gate 22 names
   its record"
  [qualified core]
  (try
    (let [cir (if core (cir-of-in core [] @session-sigs) [0 :defn qualified [] [1 :any "no typed core"]])
          tc (def-cert qualified cir [] @session-sigs [])
          sg (sig-of-cert (nth tc 1))]
      (when sg (swap! session-sigs (fn [m] (assoc m qualified sg))))
      (nth tc 0))
    (catch Throwable e nil)))

(defn cert-rows
  "§3 step 6: a certificate's text -> the minting session's dump rows, `<qualified> <cost line>`, in the certificate's
   own line order (records.vs reads them back by their `cost ` prefix)"
  [qualified text]
  (v-map (fn [l] (str qualified " " l))
         (v-map (fn [l] (if (and (< 0 (count l)) (= "\r" (subs l (dec (count l))))) (subs l 0 (dec (count l))) l))
                (s-split text "\n" 0))))

(defn sigma-bound?
  "§3 step 9: true when a certificate's text bounds σ (it has a `cost bound sigma` line), so its definition's module
   is metered where it is emitted (vs.analyzer/cost-sigma-note!, vs.jit-wasm/def-meter!)"
  [text]
  (let [ls (s-split text "\n" 0)]
    (loop [i 0] (cond (>= i (count ls)) false
                      (s-starts? (nth ls i) "cost bound sigma ") true
                      :else (recur (+ i 1))))))
