(ns vs.vsm.check
  "vs.vsm.check — the differential check (docs/type-system/U6-vsm-model.md §2.6): each call of a row is run twice, by
   the compiled fn (vs.vsm.observe) and by the model (vs.vsm.translate, then vs.vsm.run over VsM.eval), in one process,
   and the two answers are classified.

   A row: {:fn <fn value> :form '<the same fn's source> :params [[x :long] …] :runs n :max-no-claim 0.0}
          {:def \"ns/name\" :params … :runs n :max-no-claim 0.0}     a recorded definition
          :inputs [[…] …]   fixed argument vectors, in place of generated ones
          :model-form '<f>   the form the model translates in place of :form: the analyzer's node of the same
                             source, written by vs.vsm.node (U6 §3 step 10a)
          :mutant <keyword>  a deliberately wrong model (:add-off-by-one)
          :fuel n            the model's fuel a call (10000)

   The value verdict of a call:
     :agree      the model answers a value, VS answers the same value
     :throws     the model answers a thrown exception (or is stuck on a class), VS throws that class
     :no-claim   the model answers timeout or noclaim, or a value it cannot observe; or the row is refused
     :resource   the model's run itself failed (the runner's stack), or VS ran out of a resource
     :model-bug  anything else
   The model runs first: when it gives no claim (timeout, noclaim), the compiled fn is not called, so a row's runs end
   when the model's do (a generated input can drive a corpus loop to 2^63).
   Then, for :agree, the cost verdict: :cost-bug when a measured class count (classes 0-14) is above the model's
   count plus the scope allowance for the scopes the model opened, plus — when the model's answer is a raw long — the
   call shape's box of it (shape-boxes; ruling (ii), Q10: no bound counts it). The model's cost is an upper bound for
   a run that answers a value, as VsM.cost_sound states it (its hypothesis is R.ok); a thrown run's cost is not
   claimed (MEASURED 2026-12-17: vs.reader/inst-field's throws on [[] -7 "a"] allocate the exception: classes 3, 4, 5 and 7
   over, class 4 at 31-34, which the model, stopping at the throw, never counts).

   (check-rows rows) → {:rows :agree :throws :no-claim :model-bug :cost-bug :resource :calls
                        :model-bugs [detail …] :cost-bugs [detail …] :over-no-claim [row index …]
                        :tally {:measured {:holds :drops :freed} :model {:holds :drops :frees}}}
   (verdict-line c)  → \"VSM-DIFF: rows <n> agree <a> throws <t> no-claim <c> model-bug <m> cost-bug <k> resource <r>\"
   (passes? c)       → model-bug and cost-bug 0, agree > 0, every row within its :max-no-claim
   (scope-allowance) → the 16 class counts one scope costs the runtime, measured
   (baseline)        → the 16 class counts the observer itself allocates around a call, measured
   (census names)    → what the translator does with each named definition: {:defs :translated :refused {reason n}}
   (def-row nm ty marked?) → a recorded definition's row from unit 1's type of it (param-kinds), or nil
   (unit-n? row call) → does a bug wait on unit N: a :marked row's disagreement about numbers
   (unit-n-line c)   → \"VSM-DIFF-UNIT-N: model-bug <m> of <M> cost-bug <k> of <K>\"
   (driver-source rows) → the program `vs prove --diff` runs: the rows compiled, then the check
   (corpus-driver-source rows) → the program `vs prove --diff-corpus` runs over one namespace's rows, a part at a time
   (part-summary c)  → a part's check as the data that program prints"
  (:require [clojure.string :as str]
            [vs.vsm.model :as m]
            [vs.vsm.observe :as obs]
            [vs.vsm.run :as run]
            [vs.vsm.translate :as tr]))

;; ── inputs: edge values first, then a fixed pseudo-random sequence ───────────────────────────────────────────────────

(def ^:private long-edges
  "the box range's edges, 2^31, 2^53, and the wrap"
  [0 1 -1 2 7 -7 100 -1025 -1024 65535 65536 2147483647 2147483648 -2147483649 9007199254740992
   9223372036854775807 -9223372036854775808 3])

(def ^:private long-string
  "a string past 10,216 bytes (semantics.md:234)"
  (apply str (repeat 10217 "s")))

(def ^:private any-pool
  "the values of kind :any, a type variable's or an [:any …] parameter's: a long at each edge the box range has, then
   every other kind once"
  [0 1 -1 7 65536 2147483648 9223372036854775807 nil true "" "a" :k [] [1 2] {} {:a 1}])

(defn- lcg
  "the next state of a Lehmer generator (48271, 2^31 - 1): its products stay far inside a long"
  [s]
  (rem (* s 48271) 2147483647))

(defn- seed [row-index run param] (+ 1 (rem (+ (* 7919 (+ 1 row-index)) (* 104729 (+ 1 run)) (* 1299709 (+ 1 param))) 2147483646)))

(defn- random-long
  "a long of a width the state picks, either sign"
  [s]
  (let [a (lcg s) b (lcg a) c (lcg b)
        width (rem a 62)
        mag (rem (+ (* (rem b 1073741824) 2147483648) c) (bit-shift-left 1 width))]
    (if (even? (quot a 64)) mag (- mag))))

(defn- value-of
  "the value of a parameter of `kind` for run i of a row (j: the parameter's position)"
  [kind row-index i j]
  (let [s (seed row-index i j)
        r (lcg s)
        edge (fn [edges] (when (< i (count edges)) (nth edges (rem (+ i (* 5 j)) (count edges)))))
        pick (fn [xs] (nth xs (rem (+ i (* 5 j) (if (< i (count xs)) 0 r)) (count xs))))]
    (case kind
      :long (let [e (edge long-edges)] (if (some? e) e (random-long s)))
      :nonzero-long (let [e (edge (filterv (fn [x] (not (zero? x))) long-edges))] (if (some? e) e (let [v (random-long s)] (if (zero? v) 1 v))))
      :small-long (- (rem r 201) 100)
      :nat (let [e (edge [0 1 127 128 16383 16384 65535 65536 2147483648 9007199254740992])] (if (some? e) e (let [v (random-long s)] (if (neg? v) (- v) v))))
      :small-nat (if (< i 3) (nth [0 1 2] i) (rem r 21))
      :boolean (even? (+ i j))
      :keyword (pick [:a :b :c :k])
      :string (pick ["" "a" "hello" "héllo" "0123456789012345678901234567890123456789" long-string])
      :small-map (pick [{} {:a 1} {:a 1 :b 2} {:b 7 :c 8 :k 9}])
      :small-vec (pick [[] [1] [1 2 3] [100000 :a "s"]])
      :double (pick [0.0 1.0 -1.5 0.1 1.0e10 3.5])
      :nil nil
      :any (pick any-pool)
      (throw (ex-info (str "vs.vsm.check: no input kind " kind) {:vsm/check kind})))))

(defn inputs
  "the argument vectors of a row: its :inputs, or :runs generated ones"
  [row row-index]
  (if (some? (:inputs row))
    (vec (:inputs row))
    (mapv (fn [i] (vec (map-indexed (fn [j p] (value-of (second p) row-index i j)) (:params row))))
          (range (or (:runs row) 20)))))

;; ── a recorded definition's row, from unit 1's type of it ────────────────────────────────────────────────────────────

(def ^:private scalar-kinds
  {:long :long :boolean :boolean :string :string :keyword :keyword :double :double :nil :nil})

(defn- mentions?
  "does the type x name the type variable v anywhere"
  [x v]
  (cond (= x v) true
        (vector? x) (some (fn [y] (mentions? y v)) x)
        :else false))

(defn- var-kind
  "the kind of type variable v under the constraints cs: a long under an arithmetic one, a map under a lookup or an
   update, a vector under a count, a seq or a conj, else :any"
  [v cs]
  (let [heads (set (keep (fn [c] (when (and (vector? c) (mentions? c v)) (nth c 0))) cs))]
    (cond (or (contains? heads :Arith) (contains? heads :Num)) :long
          (or (contains? heads :Get) (contains? heads :Assoc) (contains? heads :Dissoc)) :small-map
          (or (contains? heads :Counted) (contains? heads :Seqable) (contains? heads :Conj)) :small-vec
          :else :any)))

(defn- type-kind
  "the input kind of a parameter of type t under the constraints cs, or nil when no kind generates it (a fn, an atom,
   a char)"
  [t cs]
  (cond (keyword? t) (get scalar-kinds t)
        (symbol? t) (var-kind t cs)
        (not (vector? t)) nil
        :else
        (let [h (nth t 0 nil)]
          (cond (= h :any) :any
                (= h :or) (let [ks (keep (fn [u] (when (not= u :nil) (type-kind u cs))) (rest t))]
                            (if (seq ks) (first ks) (when (some (fn [u] (= u :nil)) (rest t)) :nil)))
                (or (= h :vec) (= h :tuple) (= h :list) (= h :seq)) :small-vec
                :else nil))))

(defn param-kinds
  "unit 1's type of a definition (its record's `type 1 <type>`, read) → the input kinds of its parameters, one a
   parameter, or nil: not a fn of one arity, a rest parameter, or a parameter no kind generates"
  [ty]
  (let [[cs f] (if (and (vector? ty) (= :all (nth ty 0 nil)) (= 4 (count ty))) [(nth ty 2) (nth ty 3)] [[] ty])]
    (when (and (vector? f) (= :fn (nth f 0 nil)) (= 2 (count f)) (vector? (nth f 1)) (vector? (nth (nth f 1) 0)))
      (let [ps (nth (nth f 1) 0)]
        (when-not (some (fn [p] (= p '&)) ps)
          (let [ks (mapv (fn [p] (type-kind p cs)) ps)]
            (when (every? some? ks) ks)))))))

(def corpus-fuel
  "the model's fuel a call of a recorded definition's row (the default is 10000). A call that runs out of it costs
   time that grows faster than its fuel: MEASURED 2026-12-17 on #20's pair (main f7957e9f391), vs.ir/-ir-wrap32 on
   2^53, a loop over doubles, ran out of fuel 250 in 26.6 s and of fuel 500 in 82.4 s, and its row of 20 calls did not
   finish in 900 s at fuel 10000. The source says why it grows: VsM.mkDouble allocates a block a double, and a free
   marks its cell freed and keeps it in the heap's list, which every cell read walks"
  500)

(defn def-row
  "the differential's row of the recorded definition nm (\"ns/name\") whose type is ty, or nil (param-kinds): 20 runs,
   one for a fn of no parameters, each at corpus-fuel. :marked names a definition whose namespace carries
   the language marker on its ns form (the key unit N removes; this file does not spell it, UN §4): its compiled code
   answers JavaScript's numbers until unit N moves it (U6 §2.6)"
  [nm ty marked?]
  (let [ks (param-kinds ty)]
    (when (some? ks)
      (cond-> {:def nm :params (vec (map-indexed (fn [i k] [(symbol (str "p" i)) k]) ks))
               :runs (if (empty? ks) 1 20) :max-no-claim 1.0 :fuel corpus-fuel}
        marked? (assoc :marked true)))))

;; ── the two sides ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- rewrite
  "x with f applied to every vector in it, the innermost first"
  [f x]
  (cond (vector? x) (f (mapv (fn [y] (rewrite f y)) x))
        (map? x) (into {} (map (fn [kv] [(key kv) (rewrite f (val kv))]) x))
        :else x))

(defn- mutate
  "a deliberately wrong model of the program"
  [mutant prog]
  (case mutant
    :add-off-by-one
    (let [f (fn [x] (if (and (contains? #{:prim :primRaw} (nth x 0 nil)) (= :add (nth x 1 nil)))
                      [(nth x 0) :add [x [:lit [:vlong 1]]]]
                      x))]
      (assoc prog :code (rewrite f (:code prog)) :entry (rewrite f (:entry prog))))
    (throw (ex-info (str "vs.vsm.check: no mutant " mutant) {:vsm/check mutant}))))

(defn- translated
  "{:term program} or {:refused …} of a row"
  [row]
  (let [r (if (some? (:def row))
            (tr/translate-def (symbol (:def row)))
            (tr/translate-form (if (some? (:model-form row)) (:model-form row) (:form row))))]
    (if (and (some? (:term r)) (some? (:mutant row)))
      (assoc r :term (mutate (:mutant row) (:term r)))
      r)))

(defn- compiled
  "the row's compiled fn: its :fn, or the definition its :def names"
  [row]
  (if (some? (:fn row)) (:fn row) (symbol (:def row))))

(defn- exact-text [x] (pr-str x))

(defn same?
  "are two observed values the same value of the same kind (a long is not a BigInt, a vector is not a list)"
  [a b]
  (cond (and (double? a) (double? b)) (= (m/double-bits a) (m/double-bits b))
        (or (double? a) (double? b)) false
        (and (number? a) (number? b)) (= (exact-text a) (exact-text b))
        (and (vector? a) (vector? b)) (and (= (count a) (count b)) (every? (fn [i] (same? (nth a i) (nth b i))) (range (count a))))
        (or (vector? a) (vector? b)) false
        (and (map? a) (map? b)) (and (= (count a) (count b))
                                     (every? (fn [kv] (and (contains? b (key kv)) (same? (val kv) (get b (key kv))))) a))
        (or (map? a) (map? b)) false
        (and (set? a) (set? b)) (= a b)
        (or (set? a) (set? b)) false
        (and (sequential? a) (sequential? b)) (let [a (vec a) b (vec b)] (same? a b))
        :else (= a b)))

(def ^:private resource-classes #{"StackOverflowError" "OutOfMemoryError" "RangeError" "InternalError"})

(defn- value-verdict
  "[verdict detail] of one call: the model's answer mo beside the observation ob"
  [mo ob]
  (let [res (:result ob)
        vs-threw (:thrown res)]
    (cond
      (some? (:runner-threw mo)) [:resource (:runner-threw mo)]
      (and (some? vs-threw) (contains? resource-classes vs-threw)) [:resource vs-threw]
      (or (= :timeout (:ans mo)) (= :noclaim (:ans mo))) [:no-claim (or (:why mo) "timeout")]
      (= :stuck (:ans mo)) (if (= vs-threw (:class mo)) [:throws nil] [:model-bug (str "the model is stuck on " (:class mo))])
      (some? (:thrown mo)) (if (= vs-threw (:class (:thrown mo)))
                             [:throws nil]
                             [:model-bug (str "the model throws " (:class (:thrown mo)))])
      (:opaque mo) (if (some? vs-threw) [:model-bug "the model answers a value"] [:no-claim "opaque"])
      (some? vs-threw) [:model-bug "the model answers a value"]
      (same? (:value mo) (:ok res)) [:agree nil]
      :else [:model-bug "the values differ"])))

(defn- model-run [prog args fuel]
  (try (run/run {:prog (tr/call-term prog args) :fuel fuel})
       (catch :default e {:runner-threw (str (ex-message e))})))

;; ── what the harness and a scope cost, measured ──────────────────────────────────────────────────────────────────────

(def ^:private measured (atom {}))

(defn- minus [a b] (mapv (fn [x y] (let [d (- x y)] (if (neg? d) 0 d))) a b))

(defn baseline
  "the 16 class counts the observer allocates around a call that allocates nothing (the least of three laps)"
  []
  (or (:baseline @measured)
      (let [f (fn [] nil)
            laps (mapv (fn [_] (:allocs (obs/observe f []))) (range 3))
            b (reduce (fn [a l] (mapv min a l)) laps)]
        (swap! measured assoc :baseline b)
        b)))

(defn- body-one [x] (let [v [x x]] (count v)))
(defn- body-two [x] (let [v [x x] w [x x]] (+ (count v) (count w))))

(defn scope-allowance
  "the 16 class counts one scope costs the runtime: a fn body that logs one block, lapped, minus the block — the block
   itself measured as the difference a second one makes"
  []
  (or (:allowance @measured)
      (let [base (baseline)
            obs1 (fn [f] (reduce (fn [a l] (mapv min a l)) (mapv (fn [_] (minus (:allocs (obs/observe f [7])) base)) (range 3))))
            one (obs1 body-one)
            two (obs1 body-two)
            block (minus two one)
            a (minus one block)]
        (swap! measured assoc :allowance a)
        a)))

(defn- in-perm? [i] (and (>= i -1024) (<= i 65535)))
(defn- in-i32? [i] (and (>= i -2147483648) (<= i 2147483647)))
(defn- lo32 [i] (let [u (bit-and i 4294967295)] (if (>= u 2147483648) (- u 4294967296) u)))

(defn shape-boxes
  "the class-3 blocks the call shape may take to box a frame's raw long answer i: none in the permanent range; one in
   i32 range (box-i32); past it vs.core/rt-lng-bits over its two words, each an INT32 box first, and the long's own box
   (the rung body, jit_wasm.vs) — the boxed body's row call takes one"
  [i]
  (cond (in-perm? i) 0
        (in-i32? i) 1
        :else (+ 1 (if (in-perm? (bit-shift-right i 32)) 0 1) (if (in-perm? (lo32 i)) 0 1))))

(defn- cost-verdict
  "nil, or the detail of a cost bug: the classes where the measured count is above the model's bound"
  [mo ob]
  (let [base (baseline)
        allow (scope-allowance)
        scopes (or (:scopes (:cost mo)) 0)
        model (:allocs (:cost mo))
        shape (if (and (:raw-long mo) (integer? (:value mo))) (shape-boxes (:value mo)) 0)
        got (minus (:allocs ob) base)
        over (filterv (fn [c] (> (nth got c) (+ (nth model c) (* scopes (nth allow c)) (if (= c 3) shape 0))))
                      (range 15))]
    (when (seq over)
      {:classes over :measured got :model model :scopes scopes :shape shape})))

;; ── the check ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn refusal-detail
  "a refused row's no-claim detail: `refused <reason>`, and for :unmodelled-fn the function the model has no
   definition of (the refused form's head), so the corpus's no-claims name what to model next"
  [refused]
  (let [f (:form refused)
        h (if (seq? f) (first f) f)]
    (if (and (= :unmodelled-fn (:reason refused)) (symbol? h))
      (str "refused " (:reason refused) " " h)
      (str "refused " (:reason refused)))))

(def ^:private timeout-cutoff
  "the model's timeouts after which a row's remaining calls are not run: the first. A row's inputs are generated edges
   first, small ones before large, so its calls after a timeout are mostly larger. MEASURED 2026-12-17 on #20's pair (main
   f7957e9f391): vs.ir/-ir-wrap32, whose loop runs 2^21 times on 2^53 and 2^31 on -2^63, did not finish its 20 calls
   alone in 60 s, while vs.ir's other first 12 rows took 0.6-19 s each, and vs.ir's part of rows 0-63 ran 22 minutes
   without answering"
  1)

(def ^:private timeout-skipped
  (str "timeout: not run, the model timed out on " timeout-cutoff " calls of this row"))

(defn- call-verdict
  "one call of a translated row: the model's run, the compiled fn's (unless the model gives no claim), the verdicts"
  [t f fuel args]
  (let [mo (model-run (:term t) args fuel)
        skip? (and (nil? (:runner-threw mo)) (or (= :timeout (:ans mo)) (= :noclaim (:ans mo))))
        ob (if skip? {:result {:ok nil} :allocs (vec (repeat 16 0))} (obs/observe f args))
        [v detail] (value-verdict mo ob)
        cost (when (and (= v :agree) (some? (:cost mo))) (cost-verdict mo ob))]
    {:verdict v :args args :detail detail :cost-bug cost
     :vs (:result ob) :model (select-keys mo [:ans :value :thrown :class :why :opaque])
     :tally (:tally ob) :model-cost (select-keys (:cost mo) [:holds :drops :frees])}))

(defn- check-row [row row-index]
  (let [t (translated row)
        ins (inputs row row-index)
        f (compiled row)
        fuel (or (:fuel row) 10000)]
    (if (some? (:refused t))
      {:calls (mapv (fn [args] {:verdict :no-claim :args args :detail (refusal-detail (:refused t))}) ins)}
      {:calls
       ;; the model first: an input it cannot finish in its fuel (a loop to 2^63) is a no-claim, and the compiled fn is
       ;; not called on it, so a row's runs end when the model's do (a corpus row's inputs are generated). Once the
       ;; model has timed out on timeout-cutoff calls of a row, the row's remaining calls are no-claims it does not run
       (loop [cs [] timeouts 0 more (seq ins)]
         (cond
           (nil? more) cs
           (>= timeouts timeout-cutoff)
           (recur (conj cs {:verdict :no-claim :args (first more) :detail timeout-skipped}) timeouts (next more))
           :else
           (let [c (call-verdict t f fuel (first more))]
             (recur (conj cs c) (if (= :timeout (get-in c [:model :ans])) (inc timeouts) timeouts) (next more)))))})))

(defn- add-tally [a b] (merge-with + a (select-keys b (keys a))))

(defn- past-2-53? [x] (and (integer? x) (or (> x 9007199254740992) (< x -9007199254740992))))

(defn- numeric-in? [x]
  (cond (number? x) true
        (or (sequential? x) (set? x)) (some (fn [y] (numeric-in? y)) x)
        (map? x) (some (fn [kv] (or (numeric-in? (key kv)) (numeric-in? (val kv)))) x)
        :else false))

(defn unit-n?
  "does this call's disagreement wait on unit N: its row is :marked (a language-marked definition, whose compiled code
   answers JavaScript's numbers until unit N moves it, U6 §2.6), and the disagreement is about numbers — an argument a
   long past ±2^53, an answer holding a number on either side, or a thrown ArithmeticException on either side"
  [row c]
  (boolean
   (and (:marked row)
        (or (some (fn [a] (past-2-53? a)) (:args c))
            (numeric-in? (get-in c [:vs :ok]))
            (numeric-in? (get-in c [:model :value]))
            (= "ArithmeticException" (get-in c [:vs :thrown]))
            (= "ArithmeticException" (get-in c [:model :class]))
            (= "ArithmeticException" (get-in c [:model :thrown :class]))))))

(defn unit-n-line
  "the line naming the bugs that wait on unit N: `VSM-DIFF-UNIT-N: model-bug <m> of <M> cost-bug <k> of <K>`"
  [c]
  (str "VSM-DIFF-UNIT-N: model-bug " (count (filter (fn [b] (:unit-n b)) (:model-bugs c))) " of " (:model-bug c)
       " cost-bug " (count (filter (fn [b] (:unit-n b)) (:cost-bugs c))) " of " (:cost-bug c)))

(defn check-rows
  "the differential over the rows. The baseline and the scope allowance are measured first: the first observed call of
   a process pays the observer's first-use blocks, one class 3 and one class 4 (MEASURED 2026-12-14 with
   vs.memstat/lap! on the installed pair 4be8653ef and the probe pairs a97ad26c33840f1b and 998eb162ad9b1897: a
   do-nothing call read [0 0 0 1 6 3 …] first and [0 0 0 0 5 3 …] after). Measured lazily, after the first row's first
   call, the baseline left that call alone with them, and vsm_node_test read a cost-bug on (+ x y) at [0 -7]"
  [rows]
  (baseline)
  (scope-allowance)
  (let [results (vec (map-indexed (fn [i row] (assoc (check-row row i) :row i :spec row)) rows))
        calls (vec (mapcat (fn [r] (map (fn [c] (assoc c :row (:row r))) (:calls r))) results))
        n-of (fn [v] (count (filter (fn [c] (= v (:verdict c))) calls)))
        named (fn [c] (let [row (nth rows (:row c))] (or (:def row) (pr-str (:form row)))))
        over (filterv (fn [r]
                        (let [n (count (:calls r))
                              nc (count (filter (fn [c] (= :no-claim (:verdict c))) (:calls r)))]
                          (and (pos? n) (> (/ (double nc) (double n)) (double (or (:max-no-claim (:spec r)) 1.0))))))
                      results)]
    {:rows (count rows)
     :calls (count calls)
     :agree (n-of :agree) :throws (n-of :throws) :no-claim (n-of :no-claim) :model-bug (n-of :model-bug)
     :resource (n-of :resource)
     :cost-bug (count (filter (fn [c] (some? (:cost-bug c))) calls))
     :model-bugs (mapv (fn [c] {:row (named c) :args (:args c) :detail (:detail c) :vs (:vs c) :model (:model c)
                                :unit-n (unit-n? (nth rows (:row c)) c)})
                       (filter (fn [c] (= :model-bug (:verdict c))) calls))
     :cost-bugs (mapv (fn [c] (assoc (:cost-bug c) :row (named c) :args (:args c) :unit-n (unit-n? (nth rows (:row c)) c)))
                      (filter (fn [c] (some? (:cost-bug c))) calls))
     :no-claims (frequencies (map :detail (filter (fn [c] (= :no-claim (:verdict c))) calls)))
     :over-no-claim (mapv :row over)
     :tally {:measured (reduce add-tally {:holds 0 :drops 0 :freed 0} (keep :tally calls))
             :model (reduce add-tally {:holds 0 :drops 0 :frees 0} (keep :model-cost calls))}}))

(defn verdict-line
  "the differential's one line"
  [c]
  (str "VSM-DIFF: rows " (:rows c) " agree " (:agree c) " throws " (:throws c) " no-claim " (:no-claim c)
       " model-bug " (:model-bug c) " cost-bug " (:cost-bug c) " resource " (:resource c)))

(defn passes?
  "does the check pass: no model bug, no cost bug, some agreement, every row within its :max-no-claim"
  [c]
  (and (= 0 (:model-bug c)) (= 0 (:cost-bug c)) (pos? (:agree c)) (empty? (:over-no-claim c))))

;; ── `vs prove --diff`'s program ──────────────────────────────────────────────────────────────────────────────────────

(defn row-namespaces
  "the namespaces the rows' :def entries name, sorted"
  [rows]
  (vec (sort (distinct (keep (fn [r] (when (some? (:def r)) (namespace (symbol (:def r))))) rows)))))

(defn- call-text
  "a :def row's compiled fn, as the text of a lambda that calls the definition directly. A compiled program does not
   intern as a var a definition the core carries: (resolve 'vs.compiler-utils/form-count) and (resolve 'vs.core/inc)
   answer nil there while a direct call answers (MEASURED 2026-12-17, main f7957e9f391, bin/vs run of a probe; a
   linked library's var, clojure.string/join, resolves), so the row's program holds the call, and passes no fn as a
   value"
  [r]
  (let [ps (mapv (fn [p] (str (first p))) (:params r))]
    (str "(fn [" (str/join " " ps) "] (" (:def r) (apply str (map (fn [p] (str " " p)) ps)) "))")))

(defn- row-text
  "a row as program text: a :form row's fn compiled beside its quoted form (§2.6: the row carries both, so no eval), a
   :def row's definition called by a lambda (call-text)"
  [r]
  (let [rest-text (str "(quote " (pr-str (dissoc r :fn :form)) ")")]
    (cond (some? (:form r)) (str "(assoc " rest-text " :fn " (pr-str (:form r)) " :form (quote " (pr-str (:form r)) "))")
          (some? (:def r)) (str "(assoc " rest-text " :fn " (call-text r) ")")
          :else rest-text)))

(defn driver-source
  "the text of the program `vs prove --diff` runs over rows read as data: it links vs.vsm.check and every namespace a
   :def row names, writes each row as program text (row-text), prints the verdict line and one line per model bug and
   cost bug, and exits 0 iff the check passes"
  [rows]
  (str "(ns vsm-diff-driver\n  (:require [vs.vsm.check :as chk]"
       (apply str (map (fn [n] (str "\n            [" n "]")) (row-namespaces rows)))
       "))\n\n(def rows\n  ["
       (str/join "\n   " (map (fn [r] (row-text r)) rows))
       "])\n\n(let [c (chk/check-rows rows)]\n"
       "  (doseq [b (:model-bugs c)] (println \"model-bug\" (pr-str b)))\n"
       "  (doseq [b (:cost-bugs c)] (println \"cost-bug\" (pr-str b)))\n"
       "  (println (chk/verdict-line c))\n"
       "  (System/exit (if (chk/passes? c) 0 1)))\n"))

(def part-keys
  "the counts a part's summary carries"
  [:rows :calls :agree :throws :no-claim :model-bug :resource :cost-bug])

(defn part-summary
  "a part's check as the data its program prints: the counts, the bugs (each argument, answer and model clipped to 240
   characters) and the no-claims by detail"
  [c]
  (let [clip (fn [x] (let [s (pr-str x)] (if (> (count s) 240) (str (subs s 0 240) "…") s)))
        shown (fn [b] (cond-> (assoc b :args (clip (:args b)))
                        (contains? b :vs) (assoc :vs (clip (:vs b)))
                        (contains? b :model) (assoc :model (clip (:model b)))))]
    (merge (select-keys c part-keys)
           {:model-bugs (mapv (fn [b] (shown b)) (:model-bugs c))
            :cost-bugs (mapv (fn [b] (shown b)) (:cost-bugs c))
            :no-claims (:no-claims c)})))

(def ^:private corpus-chunk
  "rows a `(def rows-<k> …)` form of the corpus program holds: the program is many forms, never one large one"
  64)

(defn corpus-driver-source
  "the text of the program `vs prove --diff-corpus` runs over one namespace's :def rows: it links vs.vsm.check,
   vs.vsm.translate and the rows' namespaces (vs.core is always linked), holds each row as program text (row-text) in
   forms of corpus-chunk rows, and, run with the words <tree> <from> <n>, checks rows [from, from + n) against the
   tree's records/ and prints one line `VSM-DIFF-PART: <part-summary>`"
  [rows]
  (let [chunks (partition-all corpus-chunk rows)]
    (str "(ns vsm-corpus-driver\n  (:require [vs.vsm.check :as chk]\n            [vs.vsm.translate :as tr]"
         (apply str (map (fn [n] (str "\n            [" n "]")) (remove (fn [n] (= n "vs.core")) (row-namespaces rows))))
         "))\n"
         (apply str (map-indexed (fn [k ch] (str "\n(def rows-" k "\n  [" (str/join "\n   " (map (fn [r] (row-text r)) ch)) "])\n"))
                                 chunks))
         "\n(def rows (reduce (fn [a b] (into a b)) [] ["
         (str/join " " (map (fn [k] (str "rows-" k)) (range (count chunks))))
         "]))\n\n(let [[root from n] *command-line-args*\n"
         "      from (min (parse-long from) (count rows))\n"
         "      part (subvec rows from (min (count rows) (+ from (parse-long n))))]\n"
         "  (tr/set-tree! root)\n"
         "  (println (str \"VSM-DIFF-PART: \" (pr-str (chk/part-summary (chk/check-rows part)))))\n"
         "  (System/exit 0))\n")))

;; ── the census: what the translator does with a set of definitions ───────────────────────────────────────────────────

(defn census
  "over the named definitions (\"ns/name\"): how many the translator translates and how many it refuses, by reason"
  [names]
  (reduce (fn [acc nm]
            (let [r (try (tr/translate-def (symbol nm)) (catch :default e {:refused {:reason :translator-error}}))]
              (if (some? (:term r))
                (update acc :translated inc)
                (update-in acc [:refused (:reason (:refused r))] (fn [n] (inc (or n 0)))))))
          {:defs (count names) :translated 0 :refused {}}
          names))

(defn census-line
  "the census's one line: the ops with a rule, then the definitions"
  [c]
  (str "VSM-CENSUS: ops " (count m/ops) " ruled " (count m/ruled-ops) " defs " (:defs c) " translated " (:translated c)
       " refused " (reduce + 0 (vals (:refused c)))
       (apply str (map (fn [kv] (str " " (name (key kv)) " " (val kv))) (sort-by (fn [kv] (name (key kv))) (:refused c))))))
