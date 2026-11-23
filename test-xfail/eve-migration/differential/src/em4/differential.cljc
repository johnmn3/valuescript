(ns em4.differential
    "EM4 C5 — the differential suite: one seeded op sequence driven through two
   implementations of the same collections, compared after every op.

   - The generator is eve's own portable PRNG (eve.net.run's xorshift32), so every host draws the same ops from a seed;
     an op is data ([:assoc k v], [:pop], ...), so a sequence can be printed, kept and replayed.
   - An implementation is a map of fns over one collection kind (impl-host: the host's own collections — on VS the
     kernel's; impl-eve: eve's, built by eve's constructors and driven through eve.core, the vocabulary every eve value
     answers on every host).
   - After each op the step's digest: [op-index op result count hash seq] — result, count and seq in a canonical text
     of this namespace's own (canon), so a digest is the same string on every host that agrees; the seq of a map or a
     set in canonical order, of a vector, list or sorted collection in its own order.
   - `trace` runs one seed and answers its digests; the kernel's traces are recorded (record.vs, VS's own collections)
     and every other run is compared against them (replay.clj on the JVM and babashka; vs_differential.vs on VS).

   Kinds: :map :vec :set :list :sorted-map :sorted-set :atom. Sizes: an op sequence of n ops over a key domain sized
   to collide (assoc over existing keys, dissoc hits and misses)."
    (:require [clojure.string]))

;; ── the generator: eve.net.run's xorshift32 ─────────────────────────────────────────────────────────────────────
;; (inlined, not required: eve.net.run's ns pulls the network atom's platform into a VS kernel program)
(defn- rng [seed] (let [s (mod seed 4294967296)] (if (zero? s) 2463534242 s)))
(defn- xs32 [x]
       (let [m (fn [v] (mod v 4294967296))
             x (m (bit-xor x (m (* x 8192))))
             x (m (bit-xor x (quot x 131072)))
             x (m (bit-xor x (m (* x 32))))]
            x))
(defn- draw "[an integer in [0, n), the next state]" [st n]
       (let [x (xs32 st)] [(long (quot (* x n) 4294967296)) x]))

(def scalar-keys
     "The keys of every kind CORRECTNESS §1 names that a VS user namespace and Clojure both hold: nil, booleans, longs at
   the int32 and int64 boundaries, doubles (1 and 1.0 distinct keys, as in Clojure), strings, keywords, symbols, a
   char, a uuid, nested collections as keys."
     [nil true false 0 1 -1 1.0 0.5 -1.25 2147483647 2147483648 -2147483648 -2147483649 9223372036854775807
      -9223372036854775808 "" "a" "b" :a :b :ns/k 'sym 'ns/sym \a #uuid "550e8400-e29b-41d4-a716-446655440000"
      [1 2] {:n 1} #{:s}])

(defn- gen-key [st domain]
       (let [[c st] (draw st 4)]
            (if (zero? c)
                (let [[i st] (draw st (count scalar-keys))] [(nth scalar-keys i) st])
                (let [[i st] (draw st domain)] [(keyword (str "k" i)) st]))))

(defn- gen-val [st]
       (let [[c st] (draw st 8)]
            (case c
                  0 (let [[i st] (draw st (count scalar-keys))] [(nth scalar-keys i) st])
                  1 (let [[i st] (draw st 100)] [[i (str "v" i)] st])
                  2 (let [[i st] (draw st 100)] [{:i i :s (str "v" i)} st])
                  (let [[i st] (draw st 1000000)] [i st]))))

(defn- pick
       "the op name a draw names, over [[weight name] ...]"
       [st table]
       (let [total (reduce + (map first table))
             [r st] (draw st total)]
            [(loop [[[w nm] & more] table acc 0] (if (< r (+ acc w)) nm (recur more (+ acc w)))) st]))

(def op-tables
     {:map [[30 :assoc] [12 :dissoc] [12 :get] [8 :contains?] [4 :find] [4 :update] [3 :merge] [3 :select-keys]
            [3 :transient]]
      :vec [[35 :conj] [8 :pop] [14 :nth] [14 :assoc-n] [5 :peek] [4 :subvec] [4 :rseq] [3 :transient]]
      :set [[40 :conj] [20 :disj] [24 :contains?] [3 :transient]]
      :list [[45 :conj] [15 :pop] [15 :first] [8 :rest]]
      :sorted-map [[35 :assoc] [15 :dissoc] [15 :get] [8 :subseq] [8 :rsubseq]]
      :sorted-set [[40 :conj] [20 :disj] [15 :contains?] [8 :subseq] [8 :rsubseq]]
      :atom [[30 :swap-assoc] [10 :swap-dissoc] [5 :reset] [6 :cas-current] [6 :cas-stale] [8 :swap-vals] [10 :deref]]})

(defn gen-ops
      "n ops of kind over a key domain of size domain, from seed: a vector of ops (data)"
      [seed kind n domain]
      (loop [i 0 st (rng (+ (* 7919 seed) (get {:map 1 :vec 2 :set 3 :list 4 :sorted-map 5 :sorted-set 6 :atom 7} kind))) ops []]
            (if (>= i n)
                ops
                (let [[op st] (pick st (get op-tables kind))
                      sorted? (contains? #{:sorted-map :sorted-set} kind)
                      [k st] (if sorted? (let [[x st] (draw st domain)] [(- x (quot domain 2)) st]) (gen-key st domain))
                      [v st] (gen-val st)
                      [j st] (draw st 1000003)
                      op (case op
                               (:assoc :swap-assoc :swap-vals) [op k v]
                               (:dissoc :get :contains? :find :update :disj :swap-dissoc :subseq :rsubseq) [op k]
                               :conj [op (if (= kind :vec) v k)]
                               :merge [op {k v (keyword (str "m" (mod j 7))) j}]
                               :select-keys [op [k (keyword (str "k" (mod j domain)))]]
                               :transient [op (vec (for [x (range 4)] (let [kk (keyword (str "k" (mod (+ j x) domain)))]
                                                                           (case kind :vec [:conj! (+ j x)]
                                                                                 :set [(if (even? x) :conj! :disj!) kk]
                                                                                 [(if (< x 3) :assoc! :dissoc!) kk (+ j x)]))))]
                               (:nth :assoc-n :subvec) [op j v]
                               :reset [op {k v}]
                               (:cas-current :cas-stale) [op k v]
                               [op])]
                     (recur (inc i) st (conj ops op))))))

;; ── the canonical text: the same string on every host for the same value ────────────────────────────────────────
(declare canon)
(defn- canon-seq [xs] (clojure.string/join " " (map canon xs)))
(defn canon
      "x as a canonical text: scalars by their printed name, a map's entries and a set's elements sorted by their own
   canonical text, sequentials in order. x is a host value (an implementation's ->host has walked any eve value)."
      [x]
      (cond
       (nil? x) "nil"
       (string? x) (str "\"" x "\"")
       (keyword? x) (str x)
       (symbol? x) (str "'" x)
       (char? x) (str "\\" x)
       (uuid? x) (str "#uuid " x)
       (boolean? x) (str x)
       (map? x) (str "{" (clojure.string/join " " (sort (map (fn [[k v]] (str (canon k) " " (canon v))) x))) "}")
       (set? x) (str "#{" (clojure.string/join " " (sort (map canon x))) "}")
       (vector? x) (str "[" (canon-seq x) "]")
       (seq? x) (str "(" (canon-seq x) ")")
       (number? x) (str x)
       :else (str "?" (pr-str x))))

;; ── the implementations ─────────────────────────────────────────────────────────────────────────────────────────
(defn- apply-transient [t ops conj! assoc! dissoc! disj!]
       (reduce (fn [t [o a b]] (case o :conj! (conj! t a) :assoc! (assoc! t a b) :dissoc! (dissoc! t a) :disj! (disj! t a)))
               t ops))

(defn impl-host
      "The host's own collections (on VS: the kernel's; on the JVM: Clojure's): clojure.core throughout."
      []
      {:name :host
       :empty (fn [kind] (case kind :map {} :vec [] :set #{} :list () :sorted-map (sorted-map) :sorted-set (sorted-set)))
       :atom atom
       :->host identity
       :hash hash
       :count count :seq seq :get get :contains? contains? :find find :assoc assoc :dissoc dissoc :conj conj :disj disj
       :nth nth :pop pop :peek peek :first first :rest rest :merge merge :select-keys select-keys :update update
       :subvec subvec :rseq rseq :subseq-ge (fn [c k] (subseq c >= k)) :rsubseq-le (fn [c k] (rsubseq c <= k))
       :transient (fn [c ops] (persistent! (apply-transient (transient c) ops conj! assoc! dissoc! disj!)))
       :swap! swap! :reset! reset! :compare-and-set! compare-and-set! :swap-vals! swap-vals! :deref deref})

(defn run-op
      "op applied to state through impl: [new-state result]"
      [impl kind state op]
      (let [f (fn [k] (get impl k)) [o a b] op]
           (case o
                 :assoc [((f :assoc) state a b) nil]
                 :dissoc [((f :dissoc) state a) nil]
                 :get [state ((f :get) state a ::absent)]
                 :contains? [state ((f :contains?) state a)]
                 :find [state (when-let [e ((f :find) state a)] [(key e) (val e)])]
                 :update [((f :update) state a (fn [x] [x])) nil]
                 :merge [((f :merge) state a) nil]
                 :select-keys [state ((f :select-keys) state a)]
                 :transient [((f :transient) state a) nil]
                 :conj [((f :conj) state a) nil]
                 :disj [((f :disj) state a) nil]
                 :pop (if (zero? ((f :count) state)) [state :empty] [((f :pop) state) nil])
                 :peek [state ((f :peek) state)]
                 :first [state ((f :first) state)]
                 :rest [state (vec ((f :rest) state))]
                 :nth (let [n ((f :count) state)] (if (zero? n) [state :empty] [state ((f :nth) state (mod a n))]))
                 :assoc-n (let [n ((f :count) state)] [((f :assoc) state (mod a (inc n)) b) nil])
                 :subvec (let [n ((f :count) state) i (mod a (inc n))] [state (vec ((f :seq) ((f :subvec) state i n)))])
                 :rseq [state (vec ((f :rseq) state))]
                 :subseq [state (vec (map (fn [e] (if (= kind :sorted-map) [(key e) (val e)] e)) ((f :subseq-ge) state a)))]
                 :rsubseq [state (vec (map (fn [e] (if (= kind :sorted-map) [(key e) (val e)] e)) ((f :rsubseq-le) state a)))]
      ;; an atom: state is the atom; the result the op's answer
                 :swap-assoc [state ((f :count) ((f :swap!) state (fn [m] ((f :assoc) m a b))))]
                 :swap-dissoc [state ((f :count) ((f :swap!) state (fn [m] ((f :dissoc) m a))))]
                 :reset [state ((f :count) ((f :reset!) state ((f :merge) ((f :empty) :map) a)))]
                 :cas-current [state ((f :compare-and-set!) state ((f :deref) state) ((f :assoc) ((f :deref) state) a b))]
      ;; a value the atom does not hold (compare-and-set! compares by identity): false, nothing written
                 :cas-stale [state ((f :compare-and-set!) state ((f :assoc) ((f :empty) :map) :never-held 0)
                                                          ((f :assoc) ((f :deref) state) a b))]
                 :swap-vals [state (let [[o n] ((f :swap-vals!) state (fn [m] ((f :assoc) m a b)))] [((f :count) o) ((f :count) n)])]
                 :deref [state ((f :count) ((f :deref) state))])))

(defn- fnv
       "FNV-1a 32 of text s's characters: arithmetic only, the same on every host"
       [s]
       (reduce (fn [h c] (mod (* (bit-xor h (int c)) 16777619) 4294967296)) 2166136261 (seq s)))

(defn compact
      "a canonical text as a digest keeps it: itself up to 160 characters, else #<length>:<FNV-1a>"
      [s]
      (if (<= (count s) 160) s (str "#" (count s) ":" (fnv s))))

(defn digest
      "a step's digest: [i op result count hash seq], the collection or the atom's value walked to host data first. The
   seq's canonical text is taken for a value of at most 40 elements, at every 64th step and at the last (last? true);
   between, \"-\" — a big value's text every step is garbage a compiled VS program never frees (the kernel's 1,200-op
   rows ran the slab out), and its hash still reads every element every step."
      [impl kind i op state result last?]
      (let [v (if (= kind :atom) ((get impl :deref) state) state)
            h (get impl :->host)
            n ((get impl :count) v)]
           [i (compact (canon op)) (compact (canon (h result))) n ((get impl :hash) v)
            (if (or (<= n 40) (zero? (mod i 64)) last?)
                (compact (canon (let [x (h v)] (if (contains? #{:map :set :atom} kind) x (vec (seq x))))))
                "-")]))

(defn trace
      "the digests of seed's n ops of kind through impl"
      [impl seed kind n domain]
      (let [ops (gen-ops seed kind n domain)
            init (if (= kind :atom) ((get impl :atom) ((get impl :empty) :map)) ((get impl :empty) kind))]
           (loop [i 0 state init acc []]
                 (if (>= i (count ops))
                     acc
                     (let [op (nth ops i)
                           [state' result] (try (run-op impl kind state op)
                                                (catch #?(:clj Exception :cljs :default :default Exception) e
                                                       [state [:threw (ex-message e)]]))]
                          (recur (inc i) state' (conj acc (digest impl kind i op state' result (= i (dec (count ops)))))))))))

(def suite
     "the seeds: [kind n domain seeds] rows — sizes 0-3, 31-33 (the trie's first split), 500 and 2,000 reached by
   ops over a domain that collides"
     [[:map 40 4 (range 1 6)] [:map 120 40 (range 1 4)] [:map 1200 600 [1]]
      [:vec 40 4 (range 1 6)] [:vec 160 40 (range 1 4)] [:vec 1200 600 [1]]
      [:set 40 4 (range 1 6)] [:set 120 40 (range 1 4)] [:set 1200 600 [1]]
      [:list 60 4 (range 1 4)]
      [:sorted-map 60 20 (range 1 4)] [:sorted-map 600 400 [1]]
      [:sorted-set 60 20 (range 1 4)]
      [:atom 60 8 (range 1 4)]])

(defn first-diff
      "the first step where traces a and b differ, as {:step i :a da :b db}, or nil"
      [a b]
      (loop [i 0]
            (cond
             (and (>= i (count a)) (>= i (count b))) nil
             (not= (get a i) (get b i)) {:step i :a (get a i) :b (get b i)}
             :else (recur (inc i)))))
