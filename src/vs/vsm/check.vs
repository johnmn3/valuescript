(ns vs.vsm.check
  "vs.vsm.check — the differential check (docs/type-system/U6-vsm-model.md §2.6): each call of a row is run twice, by
   the compiled fn (vs.vsm.observe) and by the model (vs.vsm.translate, then vs.vsm.run over VsM.eval), in one process,
   and the two answers are classified.

   A row: {:fn <fn value> :form '<the same fn's source> :params [[x :long] …] :runs n :max-no-claim 0.0}
          {:def \"ns/name\" :params … :runs n :max-no-claim 0.0}     a recorded definition
          :inputs [[…] …]   fixed argument vectors, in place of generated ones
          :mutant <keyword>  a deliberately wrong model (:add-off-by-one)
          :fuel n            the model's fuel a call (10000)

   The value verdict of a call:
     :agree      the model answers a value, VS answers the same value
     :throws     the model answers a thrown exception (or is stuck on a class), VS throws that class
     :no-claim   the model answers timeout or noclaim, or a value it cannot observe; or the row is refused
     :resource   the model's run itself failed (the runner's stack), or VS ran out of a resource
     :model-bug  anything else
   Then, for :agree and :throws, the cost verdict: :cost-bug when a measured class count (classes 0-14) is above the
   model's count plus the scope allowance for the scopes the model opened, plus — when the model's answer is a raw
   long — the call shape's box of it (shape-boxes; ruling (ii), Q10: no bound counts it) and what the observer adds
   for an answer that is a box (answer-allowance). The model's cost is an upper bound.

   (check-rows rows) → {:rows :agree :throws :no-claim :model-bug :cost-bug :resource :calls
                        :model-bugs [detail …] :cost-bugs [detail …] :over-no-claim [row index …]
                        :tally {:measured {:holds :drops :freed} :model {:holds :drops :frees}}}
   (verdict-line c)  → \"VSM-DIFF: rows <n> agree <a> throws <t> no-claim <c> model-bug <m> cost-bug <k> resource <r>\"
   (passes? c)       → model-bug and cost-bug 0, agree > 0, every row within its :max-no-claim
   (scope-allowance) → the 16 class counts one scope costs the runtime, measured
   (answer-allowance) → the 16 class counts the observer adds when its call answers a long box, beyond the box, measured
   (baseline)        → the 16 class counts the observer itself allocates around a call, measured
   (census names)    → what the translator does with each named definition: {:defs :translated :refused {reason n}}
   (driver-source rows) → the program `vs prove --diff` runs: the rows compiled, then the check"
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
      (throw (ex-info (str "vs.vsm.check: no input kind " kind) {:vsm/check kind})))))

(defn inputs
  "the argument vectors of a row: its :inputs, or :runs generated ones"
  [row row-index]
  (if (some? (:inputs row))
    (vec (:inputs row))
    (mapv (fn [i] (vec (map-indexed (fn [j p] (value-of (second p) row-index i j)) (:params row))))
          (range (or (:runs row) 20)))))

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
  (let [r (if (some? (:def row)) (tr/translate-def (symbol (:def row))) (tr/translate-form (:form row)))]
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

(defn answer-allowance
  "the 16 class counts the observer adds when the call answers a long box, beyond the box: a call of (+ x y) answering
   65,537 (one class-3 box, shape-boxes) less the baseline and that box, the least of three. MEASURED 2026-12-12: one
   class-5 block (probe 8: vs.vsm.observe of (+ x y) answering 2^53 + 1 reads class 5 at 3 against 2 for nil, a
   vector or an existing box; probe 9: the same call through a fn value, in a try or not, outside the observer reads
   none) — the observer's, not the call's; which of its steps makes it is not read yet"
  []
  (or (:answer @measured)
      (let [base (baseline)
            f (fn [x y] (+ x y))
            got (reduce (fn [a l] (mapv min a l)) (mapv (fn [_] (minus (:allocs (obs/observe f [65536 1])) base)) (range 3)))
            a (assoc got 3 (max 0 (- (nth got 3) 1)))]
        (swap! measured assoc :answer a)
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
        ans (if (pos? shape) (answer-allowance) (vec (repeat 16 0)))
        got (minus (:allocs ob) base)
        over (filterv (fn [c] (> (nth got c) (+ (nth model c) (* scopes (nth allow c)) (if (= c 3) shape 0) (nth ans c))))
                      (range 15))]
    (when (seq over)
      {:classes over :measured got :model model :scopes scopes :shape shape})))

;; ── the check ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- check-row [row row-index]
  (let [t (translated row)
        ins (inputs row row-index)
        f (compiled row)
        fuel (or (:fuel row) 10000)]
    (if (some? (:refused t))
      {:calls (mapv (fn [args] {:verdict :no-claim :args args :detail (str "refused " (:reason (:refused t)))}) ins)}
      {:calls
       (mapv (fn [args]
               (let [ob (obs/observe f args)
                     mo (model-run (:term t) args fuel)
                     [v detail] (value-verdict mo ob)
                     cost (when (and (or (= v :agree) (= v :throws)) (some? (:cost mo))) (cost-verdict mo ob))]
                 {:verdict v :args args :detail detail :cost-bug cost
                  :vs (:result ob) :model (select-keys mo [:ans :value :thrown :class :why :opaque])
                  :tally (:tally ob) :model-cost (select-keys (:cost mo) [:holds :drops :frees])}))
             ins)})))

(defn- add-tally [a b] (merge-with + a (select-keys b (keys a))))

(defn check-rows
  "the differential over the rows"
  [rows]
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
     :model-bugs (mapv (fn [c] {:row (named c) :args (:args c) :detail (:detail c) :vs (:vs c) :model (:model c)})
                       (filter (fn [c] (= :model-bug (:verdict c))) calls))
     :cost-bugs (mapv (fn [c] (assoc (:cost-bug c) :row (named c) :args (:args c)))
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

(defn driver-source
  "the text of the program `vs prove --diff` runs over rows read as data: it links vs.vsm.check and every namespace a
   :def row names, writes each :form row as its fn compiled beside its quoted form (§2.6: the row carries both, so no
   eval), prints the verdict line and one line per model bug and cost bug, and exits 0 iff the check passes"
  [rows]
  (let [row-text (fn [r]
                   (let [rest-text (str "(quote " (pr-str (dissoc r :fn :form)) ")")]
                     (if (some? (:form r))
                       (str "(assoc " rest-text " :fn " (pr-str (:form r)) " :form (quote " (pr-str (:form r)) "))")
                       rest-text)))]
    (str "(ns vsm-diff-driver\n  (:require [vs.vsm.check :as chk]"
         (apply str (map (fn [n] (str "\n            [" n "]")) (row-namespaces rows)))
         "))\n\n(def rows\n  ["
         (str/join "\n   " (map row-text rows))
         "])\n\n(let [c (chk/check-rows rows)]\n"
         "  (doseq [b (:model-bugs c)] (println \"model-bug\" (pr-str b)))\n"
         "  (doseq [b (:cost-bugs c)] (println \"cost-bug\" (pr-str b)))\n"
         "  (println (chk/verdict-line c))\n"
         "  (System/exit (if (chk/passes? c) 0 1)))\n")))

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
