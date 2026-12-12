(ns vs.vsm.run
  "vs.vsm.run — a call-by-value evaluator of the kernel's own terms (docs/type-system/U6-vsm-model.md §2.3, §2.6), so
   that VsM.eval, the definition vs.vsm.kernel checked, is what runs: there is no second model here.

   A closed term is compiled once into VS closures and applied. Types, propositions and proofs are erased (they
   answer nil). A Nat is a VS integer; a constructor application is the vector [index field …] (its parameters
   erased); a function takes one argument. A recursor takes its minor premises UNEVALUATED and the hypothesis for a
   recursive field as a cell forced where the arm reads it, so `if` and `match` run one arm and a function by
   recursion on its fuel runs no deeper than it reads.

   The natives are the kernel's own Nat extension (vs.vsm.kernel: Nat.add sub mul div mod beq ble) and VsM.pow2; every
   other constant runs from its checked definition.

   OUTSIDE the trust base: `the-kernel-agrees-with-the-runner` (test/vs/vsm_model_test.vs) pins one evaluation to the
   kernel's by rfl, and the differential check (§2.6) pins the model to VS.

   machine  an environment's compiled definitions
   value    the value of a closed term
   run      one program under VsM.eval → {:ans :value :thrown :cost :trace :class :why}"
  (:require [clojure.string :as str]
            [vs.vsm.kernel :as k]
            [vs.vsm.model :as m]))

(defn- fail! [& parts] (throw (ex-info (str "vs.vsm.run: " (apply str parts)) {:vsm/run true})))

;; ── values ───────────────────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private b-false [0])
(def ^:private b-true [1])

(defn- apply1 [f a] (if (nil? f) nil (f a)))

(defn- lazy-cell
  "a cell that computes (f) once, when first read"
  [f]
  (let [a (atom nil)]
    (fn []
      (let [b @a]
        (if (some? b)
          (nth b 0)
          (let [v (f)] (reset! a [v]) v))))))

(defn- pow2 [n] (loop [r 1 i n] (if (zero? i) r (recur (*' r 2) (- i 1)))))

(def ^:private natives
  "a constant's native value, in a vector"
  {"Nat.zero" [0]
   "Nat.succ" [(fn [a] (+' a 1))]
   "Nat.pred" [(fn [a] (if (zero? a) 0 (- a 1)))]
   "Nat.add" [(fn [a] (fn [b] (+' a b)))]
   "Nat.sub" [(fn [a] (fn [b] (if (< a b) 0 (- a b))))]
   "Nat.mul" [(fn [a] (fn [b] (*' a b)))]
   "Nat.div" [(fn [a] (fn [b] (if (zero? b) 0 (quot a b))))]
   "Nat.mod" [(fn [a] (fn [b] (if (zero? b) a (rem a b))))]
   "Nat.beq" [(fn [a] (fn [b] (if (= a b) b-true b-false)))]
   "Nat.ble" [(fn [a] (fn [b] (if (<= a b) b-true b-false)))]
   "VsM.pow2" [pow2]})

(defn- collect
  "a function of n arguments, one at a time, that answers (f [a1 … an])"
  [n acc f]
  (if (zero? n)
    (f acc)
    (fn [x] (collect (- n 1) (conj acc x) f))))

(defn- ctor-value [cidx np nf]
  (if (zero? (+ np nf))
    [cidx]
    (collect (+ np nf) [] (fn [args] (into [cidx] (subvec args np))))))

;; ── recursors ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- index-of [xs x] (loop [i 0] (cond (= i (count xs)) -1 (= (nth xs i) x) i :else (recur (inc i)))))

(defn- ctor-shape
  "{:nf fields :recs [[field target-type-index] …]} of a constructor"
  [env all cname]
  (let [d (k/decl env cname)
        np (:params d)]
    (loop [ty (:type d) i 0 recs []]
      (if (= :pi (nth ty 0))
        (if (< i np)
          (recur (nth ty 3) (inc i) recs)
          (let [fty (nth ty 2)
                _ (when (and (= :pi (nth fty 0))
                             (let [h (k/app-fn (loop [t fty] (if (= :pi (nth t 0)) (recur (nth t 3)) t)))]
                               (and (= :const (nth h 0)) (>= (index-of all (nth h 1)) 0))))
                    (fail! "a reflexive field is not run: " cname))
                h (k/app-fn fty)
                j (if (= :const (nth h 0)) (index-of all (nth h 1)) -1)]
            (recur (nth ty 3) (inc i) (if (>= j 0) (conj recs [(- i np) j]) recs))))
        {:nf (- i np) :recs recs}))))

(defn- block
  "what running a recursor of d's block needs: {:np :nm :nmin :nidx :types [{:nat :base :ctors [shape …]}]}"
  [M d]
  (let [key (first (:all d))]
    (or (get @(:blocks M) key)
        (let [env (:env M)
              types (loop [ts (:all d) base 0 acc []]
                      (if (empty? ts)
                        acc
                        (let [t (first ts)
                              cs (mapv (fn [c] (ctor-shape env (:all d) c)) (:ctors (k/decl env t)))]
                          (recur (rest ts) (+ base (count cs)) (conj acc {:nat (= t "Nat") :base base :ctors cs})))))
              b {:np (:params d) :nm (:motives d) :nmin (:minors d) :types types
                 :shapes (vec (mapcat :ctors types))}]
          (swap! (:blocks M) assoc key b)
          b))))

(defn- run-rec
  "the recursor of type tidx of block b on `major`: cminors are the minor premises, each a (fn [env extra]) over the
   fields and the cells of the hypotheses"
  [b cminors env tidx major]
  (let [t (nth (:types b) tidx)]
    (if (:nat t)
      (if (zero? major)
        ((nth cminors (:base t)) env [])
        (let [p (- major 1)]
          ((nth cminors (+ 1 (:base t))) env [p (lazy-cell (fn [] (run-rec b cminors env tidx p)))])))
      (let [cidx (nth major 0)
            recs (:recs (nth (:ctors t) cidx))
            fields (subvec major 1)
            extra (if (empty? recs)
                    fields
                    (reduce (fn [acc r]
                              (let [f (nth major (+ 1 (nth r 0))) j (nth r 1)]
                                (conj acc (lazy-cell (fn [] (run-rec b cminors env j f))))))
                            fields recs))]
        ((nth cminors (+ (:base t) cidx)) env extra)))))

(defn- skip
  "a function that takes n arguments and then is f"
  [n f]
  (if (zero? n) f (fn [_] (skip (- n 1) f))))

;; ── the compiler: a term under ctx (one flag a binder: is it a hypothesis cell?) → (fn [env]) ────────────────────────

(declare comp-term global)

(defn- comp-apply [cf cargs]
  (case (count cargs)
    0 cf
    1 (let [a0 (nth cargs 0)] (fn [env] (apply1 (cf env) (a0 env))))
    2 (let [a0 (nth cargs 0) a1 (nth cargs 1)] (fn [env] (apply1 (apply1 (cf env) (a0 env)) (a1 env))))
    3 (let [a0 (nth cargs 0) a1 (nth cargs 1) a2 (nth cargs 2)]
        (fn [env] (apply1 (apply1 (apply1 (cf env) (a0 env)) (a1 env)) (a2 env))))
    (fn [env] (reduce (fn [f ca] (apply1 f (ca env))) (cf env) cargs))))

(defn- lam-depth [t] (loop [t t n 0] (if (= :lam (nth t 0)) (recur (nth t 3) (inc n)) n)))

(defn- comp-minor
  "a minor premise over nf fields and nih hypotheses → (fn [env extra])"
  [M mt ctx shape]
  (let [nf (:nf shape) nih (count (:recs shape)) n (+ nf nih)]
    (if (>= (lam-depth mt) n)
      (let [body (loop [t mt i 0] (if (< i n) (recur (nth t 3) (inc i)) t))
            ctx2 (into (into ctx (repeat nf false)) (repeat nih true))
            cb (comp-term M body ctx2)]
        (if (zero? n)
          (fn [env extra] (cb env))
          (fn [env extra] (cb (into env extra)))))
      ;; a minor that is not written as its binders: applied to the fields and to the hypotheses, forced
      (let [cv (comp-term M mt ctx)]
        (fn [env extra]
          (loop [f (cv env) i 0]
            (if (= i (count extra))
              f
              (recur (apply1 f (if (< i nf) (nth extra i) ((nth extra i)))) (inc i)))))))))

(defn- comp-rec
  "a recursor applied to its parameters, motives and minor premises (and maybe more)"
  [M d args ctx]
  (let [b (block M d)
        np (:np b) nm (:nm b) nmin (:nmin b) nidx (:indices d)
        tidx (index-of (:all d) (:induct d))
        cminors (vec (map-indexed (fn [i mt] (comp-minor M mt ctx (nth (:shapes b) i)))
                                  (subvec args (+ np nm) (+ np nm nmin))))
        more (subvec args (+ np nm nmin))]
    (if (> (count more) nidx)
      (let [cmajor (comp-term M (nth more nidx) ctx)
            crest (mapv (fn [a] (comp-term M a ctx)) (subvec more (+ nidx 1)))]
        (comp-apply (fn [env] (run-rec b cminors env tidx (cmajor env))) crest))
      (let [n (- nidx (count more))]
        (fn [env] (skip n (fn [major] (run-rec b cminors env tidx major))))))))

(defn- rec-value
  "a recursor as a value: every argument evaluated, the hypotheses forced as an arm is entered"
  [M d]
  (let [b (block M d)
        np (:np b) nm (:nm b) nmin (:nmin b) nidx (:indices d)
        tidx (index-of (:all d) (:induct d))]
    (collect (+ np nm nmin nidx 1) []
             (fn [args]
               (let [cminors (vec (map-indexed
                                   (fn [i mv]
                                     (let [nf (:nf (nth (:shapes b) i))]
                                       (fn [env extra]
                                         (loop [f mv j 0]
                                           (if (= j (count extra))
                                             f
                                             (recur (apply1 f (if (< j nf) (nth extra j) ((nth extra j)))) (inc j)))))))
                                   (subvec args (+ np nm) (+ np nm nmin))))]
                 (run-rec b cminors [] tidx (nth args (+ np nm nmin nidx))))))))

(defn- comp-const [M nm]
  (let [nat (get natives nm)]
    (if (some? nat)
      (let [v (nth nat 0)] (fn [env] v))
      (let [d (k/decl (:env M) nm)]
        (case (:kind d)
          :ctor (let [v (ctor-value (:cidx d) (:params d) (:fields d))] (fn [env] v))
          :induct (fn [env] nil)
          :theorem (fn [env] nil)
          :rec (let [v (rec-value M d)] (fn [env] v))
          :def (let [v (global M nm)] (fn [env] v))
          (fn [env] (fail! "the constant " nm " has no value to run")))))))

(defn- comp-app [M t ctx]
  (let [f (k/app-fn t)
        args (vec (k/app-args t))
        generic (fn [] (comp-apply (comp-term M f ctx) (mapv (fn [a] (comp-term M a ctx)) args)))]
    (if (and (= :const (nth f 0)) (not (contains? natives (nth f 1))))
      (let [d (k/decl (:env M) (nth f 1))]
        (case (:kind d)
          :induct (fn [env] nil)
          :rec (if (>= (count args) (+ (:params d) (:motives d) (:minors d)))
                 (comp-rec M d args ctx)
                 (generic))
          :ctor (let [np (:params d) nf (:fields d) cidx (:cidx d)]
                  (if (= (count args) (+ np nf))
                    (let [cfs (mapv (fn [a] (comp-term M a ctx)) (subvec args np))]
                      (case nf
                        0 (let [v [cidx]] (fn [env] v))
                        1 (let [c0 (nth cfs 0)] (fn [env] [cidx (c0 env)]))
                        2 (let [c0 (nth cfs 0) c1 (nth cfs 1)] (fn [env] [cidx (c0 env) (c1 env)]))
                        3 (let [c0 (nth cfs 0) c1 (nth cfs 1) c2 (nth cfs 2)]
                            (fn [env] [cidx (c0 env) (c1 env) (c2 env)]))
                        (fn [env] (reduce (fn [acc cf] (conj acc (cf env))) [cidx] cfs))))
                    (generic)))
          (generic)))
      (generic))))

(defn- comp-term [M t ctx]
  (case (nth t 0)
    :bvar (let [idx (- (count ctx) 1 (nth t 1))]
            (when (neg? idx) (fail! "a loose bound variable"))
            (if (nth ctx idx)
              (fn [env] ((nth env idx)))
              (fn [env] (nth env idx))))
    :nat (let [n (nth t 1)] (fn [env] n))
    (:sort :pi) (fn [env] nil)
    :const (comp-const M (nth t 1))
    :app (comp-app M t ctx)
    :lam (let [cb (comp-term M (nth t 3) (conj ctx false))]
           (fn [env] (fn [x] (cb (conj env x)))))
    :let (let [cv (comp-term M (nth t 3) ctx)
               cb (comp-term M (nth t 4) (conj ctx false))]
           (fn [env] (cb (conj env (cv env)))))
    (fail! "not a term: " (pr-str t))))

(defn- global
  "the value of the definition nm, compiled and evaluated once"
  [M nm]
  (let [hit (get @(:cache M) nm)]
    (if (some? hit)
      (nth hit 0)
      (let [d (k/decl (:env M) nm)
            _ (when-not (= :def (:kind d)) (fail! nm " is not a definition"))
            v ((comp-term M (:value d) []) [])]
        (swap! (:cache M) assoc nm [v])
        v))))

;; ── the interface ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- check-layout!
  "the constructor orders the read-back below is written against"
  [env]
  (doseq [[t cs] [["Bool" ["false" "true"]]
                  ["List" ["nil" "cons"]]
                  ["Option" ["none" "some"]]
                  ["Int" ["ofNat" "negSucc"]]
                  ["VsM.Ans" ["timeout" "noclaim" "stuck" "done"]]
                  ["VsM.R" ["ok" "thrown"]]
                  ["VsM.Ds" ["dsnil" "dscons"]]
                  ["VsM.D" ["dnil" "dbool" "dlong" "ddouble" "dchar" "dstr" "dkw" "dsym" "dlist" "dvec" "dmap" "dset"
                            "dexact"]]
                  ["VsM.Ev" ["alloc" "hold" "drop" "queue" "free" "scopeOpen" "scopeClose" "casWon" "host" "evalIn"]]]]
    (let [want (mapv (fn [c] (str t "." c)) cs)
          have (vec (k/ctors env t))]
      (when-not (= want have) (fail! "the constructors of " t " are " (pr-str have) ", read back as " (pr-str want))))))

(defn machine
  "an environment's compiled definitions"
  [env]
  {:env env :cache (atom {}) :blocks (atom {})})

(def ^:private the-machine (atom nil))

(defn- vsm-machine []
  (or @the-machine
      (let [env (m/env)]
        (check-layout! env)
        (reset! the-machine (machine env)))))

(defn value
  "the value of a closed kernel term (in VsM's environment, or in machine M's)"
  ([t] (value (vsm-machine) t))
  ([M t] ((comp-term M t []) [])))

;; ── reading an answer back ───────────────────────────────────────────────────────────────────────────────────────────

(defn- norm
  "an integer as a long where it is one"
  [n]
  (if (and (<= n 9223372036854775807) (>= n -9223372036854775808)) (long n) n))

(defn- list->vec [l] (loop [l l acc []] (if (= 0 (nth l 0)) acc (recur (nth l 2) (conj acc (nth l 1))))))
(defn- text [l] (apply str (map (fn [u] (char u)) (list->vec l))))
(defn- int-of [i] (let [n (nth i 1)] (norm (if (= 0 (nth i 0)) n (- (- n) 1)))))
(defn- ds->vec [ds] (loop [ds ds acc []] (if (= 0 (nth ds 0)) acc (recur (nth ds 2) (conj acc (nth ds 1))))))

(defn- pow2d [x] (loop [r 1.0 i x] (cond (zero? i) r (pos? i) (recur (* r 2.0) (- i 1)) :else (recur (/ r 2.0) (+ i 1)))))

(defn bits->double
  "the double of an IEEE 754 binary64 bit pattern"
  [bits]
  (let [neg (>= bits 9223372036854775808N)
        mag (if neg (- bits 9223372036854775808N) bits)
        ex (long (quot mag 4503599627370496))
        frac (long (rem mag 4503599627370496))
        sign (if neg -1.0 1.0)
        inf (* 1.0e308 10.0)]
    (cond (and (= ex 2047) (zero? frac)) (* sign inf)
          (= ex 2047) (- inf inf)
          (zero? ex) (* sign (* (double frac) (pow2d -1074)))
          :else (* sign (* (double (+ frac 4503599627370496)) (pow2d (- ex 1075)))))))

(defn- exact-of [kind n d]
  (case kind
    0 (bigint n)
    1 (/ n d)
    {:exact kind :n n :d d}))

(defn datum-of
  "a value of VsM.D as a VS value"
  [d]
  (case (nth d 0)
    0 nil
    1 (= 1 (nth (nth d 1) 0))
    2 (int-of (nth d 1))
    3 (bits->double (nth d 1))
    4 (char (nth d 1))
    5 (text (nth d 1))
    6 (keyword (text (nth d 1)))
    7 (symbol (text (nth d 1)))
    8 (apply list (map datum-of (ds->vec (nth d 1))))
    9 (mapv datum-of (ds->vec (nth d 1)))
    10 (into {} (map (fn [kv] [(datum-of (nth kv 0)) (datum-of (nth kv 1))]) (partition 2 (ds->vec (nth d 1)))))
    11 (set (map datum-of (ds->vec (nth d 1))))
    12 (exact-of (nth d 1) (int-of (nth d 2)) (int-of (nth d 3)))))

(defn- event-of [e]
  (case (nth e 0)
    0 {:ev :alloc :l (nth e 1) :cls (nth e 2)}
    1 {:ev :hold :l (nth e 1)}
    2 {:ev :drop :l (nth e 1)}
    3 {:ev :queue :l (nth e 1) :epoch (nth e 2)}
    4 {:ev :free :l (nth e 1) :count (nth e 2)}
    5 {:ev :scope-open :depth (nth e 1)}
    6 {:ev :scope-close :depth (nth e 1)}
    7 {:ev :cas-won :l (nth e 1) :epoch (nth e 2)}
    8 {:ev :host :cap (text (nth e 1)) :op (text (nth e 2)) :args (mapv datum-of (ds->vec (nth e 3)))}
    9 {:ev :eval-in :ceiling (mapv text (list->vec (nth e 1)))}))

(defn- trace-of [tr] (mapv event-of (list->vec tr)))

(defn- cost-of [c]
  {:ops (list->vec (nth c 1)) :allocs (list->vec (nth c 2)) :holds (nth c 3) :drops (nth c 4) :frees (nth c 5)
   :live (nth c 6) :peak (nth c 7) :scopes (nth c 8)})

(defn- answer [M a]
  (case (nth a 0)
    0 {:ans :timeout :trace (trace-of (nth a 1))}
    1 {:ans :noclaim :why (text (nth a 1)) :trace (trace-of (nth a 2))}
    2 {:ans :stuck :class (text (nth a 1)) :trace (trace-of (nth a 2))}
    3 (let [o (nth a 1)
            r (nth o 1) heap (nth o 2)
            v (nth r 1)
            base {:ans :done :cost (cost-of (nth o 3)) :trace (trace-of (nth o 4))}]
        (if (= 0 (nth r 0))
          (let [obs (((global M "VsM.observe") heap) v)]
            (if (= 1 (nth obs 0))
              (assoc base :value (datum-of (nth obs 1)) :raw-long (= 2 (nth v 0)))
              (assoc base :value nil :opaque true)))
          (assoc base :thrown {:class (text (((global M "VsM.thrownClass") heap) v))})))))

(defn- host-value
  "the oracle {\"cap/op\" answer} as a value of VsM.Host"
  [M host]
  [0 (fn [cap]
       (fn [op]
         (fn [args]
           (let [key (str (text cap) "/" (text op))]
             (if (contains? host key)
               [1 (value M (m/datum (get host key)))]
               [0])))))])

(defn run
  "one program under VsM.eval, from the heap of its compile data (the empty heap when it has none):
     {:prog {:code {id E} :vars {\"ns/name\" V} :data [B …] :entry E} :grant {:caps [..] :constraints [..]}
      :host {\"cap/op\" answer} :fuel n}
   (terms in the short form, vs.vsm.model/term) →
     {:ans :done :value v :raw-long b :cost {:ops [113] :allocs [16] :holds :drops :frees :live :peak :scopes} :trace [event …]}
     {:ans :done :thrown {:class \"…\"} :cost … :trace …}
     {:ans :stuck :class \"…\" :trace …}   {:ans :noclaim :why \"…\" :trace …}   {:ans :timeout :trace …}
   :value is what VsM.observe reads; a value it cannot read (a fn, a cell) is :value nil :opaque true. :raw-long: the
   answer is a raw VsM.V.vlong (a frame's result the rung computed raw, which the call shape boxes)"
  [{:keys [prog grant host fuel]}]
  (let [M (vsm-machine)
        args [(value M (m/prog-term prog))
              (value M (m/grant-term (or grant {:caps [] :constraints []})))
              (host-value M (or host {}))
              [0 [0]]
              (or fuel 10000)
              [0]
              (value M (m/term (:entry prog)))
              (if (seq (:data prog))
                ((global M "VsM.Heap.ofData") (value M (m/data-term (:data prog))))
                (global M "VsM.Heap.empty"))]]
    (answer M (reduce (fn [f a] (f a)) (global M "VsM.eval") args))))
