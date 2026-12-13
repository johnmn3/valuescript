(ns vs.toolchain.build-model
  "vs.toolchain.build-model — the build model (Bazel build-out W1-A; IMPL-PLAN §3.1, §3.2):
   the reader + schema validator for bazel.vs.edn, and the read/write for bazel.lock.edn.

   bazel.vs.edn is the project's build description. Its top level is a CLOSED key set —
   an unknown top-level key is an error, because a silently ignored key is a build that
   does not mean what its author wrote. Validation (validate) throws ex-info whose
   ex-data :type names the violation class:

     :build-model/not-a-map           the top level is not a map
     :build-model/unknown-key         a top-level key outside the §3.1 schema
     :build-model/bad-version         :bazel/version missing or not 1
     :build-model/bad-module          :module missing, not a map, or :name/:version not strings
     :build-model/bad-deps            :deps not a map of known ecosystems to vectors of strings
     :build-model/bad-sister          :sisters not a map, or an entry not a map carrying :runtime
     :build-model/bad-cache           :cache not a map of :remote/:instance strings
     :build-model/bad-paths           :paths not a vector of strings (§3.1 amendment: :paths IS
                                      a known top-level key — W1-C's generator consumes it)
     :build-model/bad-reload          :reload not a map of keyword policies
     :build-model/bad-target          a :targets entry not a map carrying :label, or its
                                      :deps not a sequence
     :build-model/bad-label           a label string that does not parse (parse-label)
     :build-model/bad-unit            :unit outside #{:ns :record :lib}
     :build-model/bad-kind            :kind outside #{:library :program} (W4-D, D2)
     :build-model/over-budget         (check-analysis-budgets!) a library's inferred set past its budget
     :build-model/no-budget           (check-analysis-budgets!) a library leg with capabilities and no budget
     :build-model/bad-caps            :caps neither a set of strings nor a per-sister map
                                      of sets of strings
     :build-model/unknown-capability  a :caps name absent from vs.cap/capabilities — the
                                      registry is the single vocabulary (§3.1)
     :build-model/unresolved-dep      with {:labels …} supplied: a target :deps edge naming
                                      a label outside the known (generated ∪ override) set
     :build-model/bad-lock            a bazel.lock.edn that is not a map or carries a
                                      top-level key outside §3.2 (read-lock)
     :build-model/unrecorded-widening (lock-with-jar-deps) a re-ingested dependency jar whose
                                      proven caps widen, with no :why for its :cap-changes row
     :build-model/unproven-jar        (jar-leaf) a dependency jar's caps.edn offered as leaf
                                      facts, or a proof without an ok :cap-verdict: a jar
                                      enters a consumer only re-proven (G8,
                                      vs.toolchain.release/prove-jar)

   bazel.lock.edn is the resolved companion (§3.2): {:resolved … :targets … :caps …
   :generated-digest …}. Its canonical text comes from the minimal canonical printer
   below (render-edn): map keys and set members sorted by their printed form, so
   write → read → write is byte-identical.

   SEAM (named, W1-A): render-edn is the MINIMAL canonical printer. The canonical EDN
   encoding of record is W1-B's build-keys encoding (IMPL-PLAN §3.3); when that lands,
   render-edn is replaced by it and the lockfile's byte layout may change once, at that
   landing. Until then the contract is the round-trip: lock->text ∘ read-lock ∘
   lock->text is the identity on text."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.build-proof :as proof]))

;; ── errors ──────────────────────────────────────────────────────────────────────────────────

(defn- fail
  "Throw the violation as ex-info with the class in ex-data :type."
  [type msg data]
  (throw (ex-info (str "build-model: " msg) (assoc data :type type))))

;; ── labels ──────────────────────────────────────────────────────────────────────────────────

(def ^:private segment-re #"[A-Za-z0-9_.\-]+")

(defn- valid-segment? [s]
  (and (string? s) (not (empty? s)) (not= s ".") (not= s "..")
       (boolean (re-matches segment-re s))))

(defn parse-label
  "Parse a Bazel label — [@repo]//package[:name] — into {:repo <string|nil>
   :package <string> :name <string> :label <the input>}. A missing :name defaults
   to the package's last segment. Anything outside the grammar is
   :build-model/bad-label."
  [s]
  (when-not (string? s)
    (fail :build-model/bad-label (str "label is not a string: " (pr-str s)) {:label s}))
  (let [[repo rest]
        (if (str/starts-with? s "@")
          (let [i (str/index-of s "//")]
            (when-not (and i (> i 1) (valid-segment? (subs s 1 i)))
              (fail :build-model/bad-label (str "bad repository prefix in label: " s) {:label s}))
            [(subs s 1 i) (subs s i)])
          [nil s])]
    (when-not (str/starts-with? rest "//")
      (fail :build-model/bad-label (str "label does not start with //: " s) {:label s}))
    (let [body (subs rest 2)
          ci (str/index-of body ":")
          pkg (if ci (subs body 0 ci) body)
          name (if ci (subs body (inc ci)) nil)
          segments (if (empty? pkg) [] (str/split pkg #"/"))]
      (when-not (every? valid-segment? segments)
        (fail :build-model/bad-label (str "bad package in label: " s) {:label s}))
      (when (and ci (or (empty? name) (str/includes? name "/") (str/includes? name ":")))
        (fail :build-model/bad-label (str "bad target name in label: " s) {:label s}))
      (when (and (not ci) (empty? segments))
        (fail :build-model/bad-label (str "label names no target: " s) {:label s}))
      {:repo repo
       :package pkg
       :name (or name (last segments))
       :label s})))

(defn label?
  "True when s parses as a label."
  [s]
  (try (parse-label s) true (catch Exception _ false)))

;; ── the bazel.vs.edn schema (§3.1) ──────────────────────────────────────────────────────────

(def known-keys
  "The closed top-level key set of bazel.vs.edn (§3.1, with :paths per the W1-A ruling:
   W1-C's landed generator consumes :paths, so the validator accepts it)."
  #{:bazel/version :module :deps :sisters :targets :cache :reload :paths})

(def units "The :unit granularity dial (§3.1, §3.3)." #{:ns :record :lib})

(def ecosystems "The :deps ecosystems (§3.1)." #{:maven :pip :go :npm})

(def target-kinds
  "A target override's :kind (W4-D, D2): a :library (the default) hard-errors over budget at analysis and
   again at packaging; a :program takes the lockfile gate instead (its :caps in bazel.lock.edn may not widen
   past its declared budget)."
  #{:library :program})

(defn- check-cap-names
  [names where]
  (doseq [n names]
    (when-not (contains? cap/capabilities n)
      (fail :build-model/unknown-capability
            (str "unknown capability " (pr-str n) " in " where
                 " — the vs.cap registry is the single vocabulary")
            {:capability n :where where}))))

(defn- check-caps
  "A :caps value is a flat set of registry names, or a per-sister map
   {sister-kw #{name …}} (§3.1's per-sister budget maps)."
  [caps where]
  (cond
    (set? caps)
    (do (when-not (every? string? caps)
          (fail :build-model/bad-caps (str ":caps in " where " is not a set of strings")
                {:caps caps :where where}))
        (check-cap-names caps where))

    (map? caps)
    (doseq [[sister names] caps]
      (when-not (keyword? sister)
        (fail :build-model/bad-caps (str ":caps in " where " is keyed by a non-keyword: "
                                          (pr-str sister))
              {:caps caps :where where}))
      (when-not (and (set? names) (every? string? names))
        (fail :build-model/bad-caps (str ":caps budget for " sister " in " where
                                          " is not a set of strings")
              {:caps caps :where where}))
      (check-cap-names names (str where " " sister)))

    :else
    (fail :build-model/bad-caps (str ":caps in " where " is neither a set nor a per-sister map")
          {:caps caps :where where})))

(defn- check-target
  [t labels]
  (when-not (map? t)
    (fail :build-model/bad-target (str "target override is not a map: " (pr-str t)) {:target t}))
  (when-not (contains? t :label)
    (fail :build-model/bad-target (str "target override carries no :label: " (pr-str t)) {:target t}))
  (parse-label (:label t))
  (when (and (contains? t :unit) (not (contains? units (:unit t))))
    (fail :build-model/bad-unit (str ":unit of " (:label t) " is " (pr-str (:unit t))
                                     " — expected one of :ns :record :lib")
          {:target t :unit (:unit t)}))
  (when (and (contains? t :kind) (not (contains? target-kinds (:kind t))))
    (fail :build-model/bad-kind (str ":kind of " (:label t) " is " (pr-str (:kind t))
                                     " — expected :library or :program (D2: the two budget shapes)")
          {:target t :kind (:kind t)}))
  (when (contains? t :caps)
    (check-caps (:caps t) (str "target " (:label t))))
  (when (contains? t :deps)
    (when-not (sequential? (:deps t))
      (fail :build-model/bad-target (str ":deps of " (:label t) " is not a sequence")
            {:target t}))
    (doseq [d (:deps t)]
      (parse-label d)
      (when (and labels (not (contains? labels d)))
        (fail :build-model/unresolved-dep
              (str "target " (:label t) " depends on " d
                   ", which no generated or override target provides")
              {:target t :dep d}))))
  t)

(defn validate
  "Validate a parsed bazel.vs.edn against the §3.1 schema. Returns the config on
   success; throws ex-info with a :build-model/* :type on the first violation.
   Opts: {:labels #{<label string> …}} — when supplied, every target :deps edge
   must name a label in the set (the generated ∪ override labels), else
   :build-model/unresolved-dep."
  ([config] (validate config {}))
  ([config {:keys [labels]}]
   (when-not (map? config)
     (fail :build-model/not-a-map (str "bazel.vs.edn is not a map: " (pr-str config)) {:config config}))
   (doseq [k (keys config)]
     (when-not (contains? known-keys k)
       (fail :build-model/unknown-key (str "unknown top-level key " k
                                           " — the bazel.vs.edn schema is a closed key set")
             {:key k})))
   (when-not (= 1 (:bazel/version config))
     (fail :build-model/bad-version (str ":bazel/version is " (pr-str (:bazel/version config))
                                         " — this validator speaks version 1")
           {:version (:bazel/version config)}))
   (let [m (:module config)]
     (when-not (and (map? m) (string? (:name m)) (not (empty? (:name m)))
                    (string? (:version m)) (not (empty? (:version m))))
       (fail :build-model/bad-module (str ":module must be {:name <string> :version <string>}: "
                                          (pr-str m))
             {:module m})))
   (when (contains? config :deps)
     (let [d (:deps config)]
       (when-not (map? d)
         (fail :build-model/bad-deps (str ":deps is not a map: " (pr-str d)) {:deps d}))
       (doseq [[eco coords] d]
         (when-not (contains? ecosystems eco)
           (fail :build-model/bad-deps (str "unknown ecosystem " eco " in :deps") {:deps d :eco eco}))
         (when-not (and (vector? coords) (every? string? coords))
           (fail :build-model/bad-deps (str ":deps " eco " is not a vector of coordinate strings")
                 {:deps d :eco eco})))))
   (when (contains? config :sisters)
     (let [ss (:sisters config)]
       (when-not (map? ss)
         (fail :build-model/bad-sister (str ":sisters is not a map: " (pr-str ss)) {:sisters ss}))
       (doseq [[sister entry] ss]
         (when-not (keyword? sister)
           (fail :build-model/bad-sister (str "sister key is not a keyword: " (pr-str sister))
                 {:sisters ss :sister sister}))
         (when-not (and (map? entry) (some? (:runtime entry)))
           (fail :build-model/bad-sister (str "sister " sister
                                              " must be a map carrying :runtime: " (pr-str entry))
                 {:sisters ss :sister sister})))))
   (when (contains? config :cache)
     (let [c (:cache config)]
       (when-not (map? c)
         (fail :build-model/bad-cache (str ":cache is not a map: " (pr-str c)) {:cache c}))
       (doseq [k (keys c)]
         (when-not (contains? #{:remote :instance} k)
           (fail :build-model/bad-cache (str "unknown :cache key " k) {:cache c :key k})))
       (when (and (contains? c :remote) (not (string? (:remote c))))
         (fail :build-model/bad-cache ":cache :remote is not a string" {:cache c}))
       (when (and (contains? c :instance) (not (string? (:instance c))))
         (fail :build-model/bad-cache ":cache :instance is not a string" {:cache c}))))
   (when (contains? config :paths)
     (let [p (:paths config)]
       (when-not (and (vector? p) (every? string? p))
         (fail :build-model/bad-paths (str ":paths is not a vector of strings: " (pr-str p))
               {:paths p}))))
   (when (contains? config :reload)
     (let [r (:reload config)]
       (when-not (map? r)
         (fail :build-model/bad-reload (str ":reload is not a map: " (pr-str r)) {:reload r}))
       (doseq [[ns policy] r]
         (when-not (keyword? policy)
           (fail :build-model/bad-reload (str ":reload policy for " ns
                                              " is not a keyword: " (pr-str policy))
                 {:reload r :ns ns})))))
   (when (contains? config :targets)
     (let [ts (:targets config)]
       (when-not (sequential? ts)
         (fail :build-model/bad-target (str ":targets is not a sequence of overrides: " (pr-str ts))
               {:targets ts}))
       (doseq [t ts] (check-target t labels))))
   config))

(defn read-config
  "Parse bazel.vs.edn text (one EDN map) and validate it. Opts as in validate."
  ([text] (read-config text {}))
  ([text opts] (validate (read-string text) opts)))

;; ── bazel.lock.edn (§3.2) — the minimal canonical printer ───────────────────────────────────
;; SEAM (W1-A): this printer is minimal until W1-B's build-keys canonical EDN
;; encoding lands (§3.3); then it is replaced by that encoding. Its contract
;; until then is determinism: the same data renders the same bytes in any
;; process, so a lockfile round-trips byte-identically.

(defn render-edn
  "Canonical EDN text for data: map entries sorted by their key's printed form,
   set members sorted by printed form, vectors in order, everything else pr-str."
  [x]
  (cond
    (map? x)
    (str "{"
         (str/join " "
                   (map (fn [e] (str (render-edn (key e)) " " (render-edn (val e))))
                        (sort-by (fn [e] (pr-str (key e))) x)))
         "}")

    (set? x)
    (str "#{" (str/join " " (map render-edn (sort-by pr-str x))) "}")

    (sequential? x)
    (str "[" (str/join " " (map render-edn x)) "]")

    :else (pr-str x)))

(def lock-keys "The top-level keys of bazel.lock.edn (§3.2; :cap-changes, release-model G8: a consumer's record of a
   dependency jar's caps moving)." #{:resolved :targets :caps :generated-digest :cap-changes})

(def lock-header
  ";; bazel.lock.edn — resolved pins and proven caps (IMPL-PLAN §3.2); generated by\n;; toolchain/build-lock.vs (vs.toolchain.build-model) — do not edit by hand.\n")

(defn read-lock
  "Parse bazel.lock.edn text into its data (one EDN map; the header comment is
   skipped by the reader). Structural sanity only — byte truth is lock->text."
  [text]
  (let [lock (read-string text)]
    (when-not (map? lock)
      (fail :build-model/bad-lock (str "bazel.lock.edn is not a map: " (pr-str lock)) {:lock lock}))
    (doseq [k (keys lock)]
      (when-not (contains? lock-keys k)
        (fail :build-model/bad-lock (str "unknown top-level key " k " in bazel.lock.edn") {:key k})))
    lock))

(defn lock->text
  "The canonical file text for a lock map: the header plus render-edn."
  [lock]
  (str lock-header (render-edn lock) "\n"))

(defn skeleton-lock
  "The Wave-1 skeleton lock for a project whose census text is census-text:
   :resolved and :targets empty (no ecosystem requests to resolve, no unit
   digests before W1-B's build-keys), :caps the empty map — W4 owns the
   Layer-2 proven sets that populate it (§3.2) — and :generated-digest the
   sha256 of the census the skeleton was cut from."
  [census-text]
  {:resolved {}
   :targets {}
   :caps {}
   :generated-digest (sha/hex census-text)})

;; ── D2 budgets and the lockfile :caps (W4-D; IMPL-PLAN §3.1, §3.2, §3.6) ────────────────────
;;
;; A target's budget is its override's :caps: a flat set (every leg) or a per-sister map
;; {sister #{…}} (a sister absent from the map declares no budget for that leg). Its kind is
;; the override's :kind, :library by default. D2, kept as two distinct shapes:
;;   · a LIBRARY whose Layer-1 inferred set exceeds its budget is a HARD COMPILE ERROR at
;;     analysis (check-analysis-budgets!, :build-model/over-budget :phase :analysis), and is
;;     re-checked at Layer 2 by build-proof/check-budget! at packaging;
;;   · a PROGRAM is never a compile error: its gate is the lockfile — the proven :caps written
;;     to bazel.lock.edn may not widen past its budget (lock-caps-problems, which
;;     build-lock verify / caps-diff and check-build-lock run).
;; Inferred and proven sets share the lockfile's own shape: {label {sister #{name …}}}.

(defn- sorted-strs [xs] (vec (sort (map str xs))))

(defn- by-str [xs] (sort-by str xs))

(defn target-override
  "the :targets override map for label in config, or nil"
  [config label]
  (first (filter (fn [t] (= label (:label t))) (:targets config))))

(defn- program-rule?
  "a :rule naming a program/binary rule (glojure_program, vs_binary …): the Bazel-side form of the capability
   plan's program mode (wasi-capability-mapping IMPL-PLAN §4.4)"
  [rule]
  (and (some? rule)
       (let [n (name rule)] (or (str/ends-with? n "_program") (str/ends-with? n "_binary")))))

(defn target-kind
  "label's D2 kind in config: the override's :kind; else :program when its :rule is a *_program / *_binary
   rule; else :library (every :paths root is a library root — capability plan §4.4's library mode)"
  [config label]
  (let [t (target-override config label)]
    (or (:kind t) (if (program-rule? (:rule t)) :program :library))))

(defn leg-budget
  "label's declared budget for leg (a sister keyword) in config, or nil when none is declared"
  [config label leg]
  (let [c (:caps (target-override config label))]
    (cond (set? c) c
          (map? c) (get c leg)
          :else nil)))

(defn check-analysis-budgets!
  "Layer 1 (analysis) budget enforcement over inferred {label {sister #{…}}}: for every LIBRARY leg with a
   declared budget, inferred ⊆ budget, else the HARD COMPILE ERROR — ex-info :build-model/over-budget with
   {:phase :analysis :label :leg :capability (first name past the budget) :extra […] :budget […]}.
   A library leg with a non-empty inferred set and NO declared budget is also a compile error,
   :build-model/no-budget (capability plan §4.4). Programs are skipped here (their gate is the lockfile).
   Answers inferred."
  [config inferred]
  (doseq [label (by-str (keys inferred))
          leg (by-str (keys (get inferred label)))]
    (let [inf (get-in inferred [label leg])
          b (leg-budget config label leg)]
      ;; capability plan §4.4: a library with capability-tagged code and NO budget at all is an analyzer error
      (when (and (nil? b) (seq inf) (not= :program (target-kind config label)))
        (fail :build-model/no-budget
              (str "compile error: library " label " leg " leg " infers " (str/join ", " (sorted-strs inf))
                   " and declares no :caps budget for that leg — D2: a library with capabilities must declare its budget")
              {:phase :analysis :label label :leg leg :capability (first (sorted-strs inf))
               :extra (sorted-strs inf) :budget nil}))
      (when (and (some? b) (not= :program (target-kind config label)))
        (let [extra (sorted-strs (filter (fn [c] (not (contains? b c))) inf))]
          (when (seq extra)
            (fail :build-model/over-budget
                  (str "compile error: library " label " leg " leg " infers " (str/join ", " extra)
                       " outside its declared :caps budget " (pr-str (sorted-strs b))
                       " — D2: a library over budget is a hard compile error")
                  {:phase :analysis :label label :leg leg :capability (first extra)
                   :extra extra :budget (sorted-strs b)}))))))
  inferred)

(defn lock-caps-problems
  "the lockfile gate over lock-caps {label {sister #{…}}} (bazel.lock.edn's :caps): one problem row per
   capability that (1) is not a vs.cap registry name — {:problem :unknown-capability}, or (2) sits in a
   PROGRAM leg past its declared budget — {:problem :program-over-budget} (D2 program shape). Rows are
   {:label :leg :capability :problem}, sorted. An empty vector is a pass."
  [config lock-caps]
  (vec
   (for [label (by-str (keys lock-caps))
         leg (by-str (keys (get lock-caps label)))
         c (sorted-strs (get-in lock-caps [label leg]))
         :let [b (leg-budget config label leg)
               problem (cond (not (contains? cap/capabilities c)) :unknown-capability
                             (and (= :program (target-kind config label)) (some? b)
                                  (not (contains? b c))) :program-over-budget
                             :else nil)]
         :when problem]
     {:label label :leg leg :capability c :problem problem})))

(defn caps-diff
  "old vs new lockfile :caps -> {:added [{:label :leg :capability}] :removed […]} (sorted): what a lock
   change widens and narrows, the census CI reads for the D2 program gate"
  [old-caps new-caps]
  (let [rows (fn [a b]
               (vec (for [label (by-str (keys b))
                          leg (by-str (keys (get b label)))
                          c (sorted-strs (get-in b [label leg]))
                          :when (not (contains? (set (get-in a [label leg])) c))]
                      {:label label :leg leg :capability c})))]
    {:added (rows old-caps new-caps) :removed (rows new-caps old-caps)}))

(defn manifest-caps
  "a packaging proof manifest {label {sister {:proven #{…} :headroom #{…} …}}} -> its lockfile :caps
   {label {sister #{proven …}}}: the proven set is what ships"
  [manifest]
  (into {} (map (fn [[label legs]]
                  [label (into {} (map (fn [[leg row]] [leg (set (:proven row))]) legs))])
                manifest)))

(defn lock-with-caps
  "lock with :caps replaced by the manifest's proven sets and each target's headroom recorded in the lock
   census, :targets {label {:headroom {sister #{…}}}} (inferred ⊋ proven is headroom, not an error)"
  [lock manifest]
  (let [targets (reduce (fn [ts [label legs]]
                          (assoc-in ts [label :headroom]
                                    (into {} (map (fn [[leg row]] [leg (set (:headroom row))]) legs))))
                        (or (:targets lock) {}) manifest)]
    (assoc lock :caps (manifest-caps manifest) :targets targets)))

;; ── W7-A consumer side: a dependency jar's caps, RE-PROVEN (IMPL-PLAN §3.7; release-model G8) ───
;; A vs_wasm_jar carries META-INF/vs/caps.edn, whose :caps is its producer's lockfile proven sets
;; (vs.toolchain.build-jar/caps-manifest). A consumer does NOT take those sets as leaf facts
;; (release-model-PLAN §11.2 G8): the jar is re-proven first by vs.toolchain.release/prove-jar —
;; its records by the record proof against the jar's own caps.edn, its legs by the import proof —
;; and only that proof becomes a leaf (jar-leaf refuses a bare caps.edn). This namespace cannot
;; require vs.toolchain.release (release requires it), so the proof is computed by the caller that
;; holds the jar's bytes (toolchain/build-lock.vs, toolchain/vs-install.vs) and handed in as data.
;; The leaf's sets (the PROVEN sets) enter the consumer's bazel.lock.edn :caps, its digest and
;; verdict are pinned in :resolved {label {:jar-sha256 … :cap-verdict {:ok true …}}}, and every
;; consumer target that depends on it records the edge in :targets {label {:jar-deps [dep …]}};
;; that target's :caps is its WORLD — its own proven sets ∪ its jar deps' proven sets. So a dep
;; update that widens its caps diffs in the consumer's lockfile (caps-diff: under the jar's label
;; and under every consumer), and a consumer PROGRAM whose world widens past its budget fails the
;; D2 lockfile gate naming the capability.

(defn jar-leaf
  "a dependency jar's PROOF (vs.toolchain.release/prove-jar over the jar's bytes) -> {:label :caps
   {sister #{…}} :sha256 :cap-verdict}: the jar's re-proven sets, never its caps.edn taken on trust (G8).
   The 2-arity form (a parsed caps.edn and a sha256, the old leaf-facts call) is refused
   :build-model/unproven-jar, as is a proof whose :cap-verdict is not {:ok true …} or whose :sha256 is
   not a sha256. Hard error :build-model/bad-jar-caps on a proof that names no valid label or carries
   :caps that are not {sister #{registry name …}}"
  ([manifest jar-sha256]
   (fail :build-model/unproven-jar
         (str "jar caps.edn of " (pr-str (when (map? manifest) (:label manifest)))
              " is not a leaf fact (release-model G8): re-prove the jar with vs.toolchain.release/prove-jar"
              " and pass its proof")
         {:label (when (map? manifest) (:label manifest)) :sha256 jar-sha256}))
  ([proof]
   (when-not (and (map? proof) (map? (:cap-verdict proof)) (true? (:ok (:cap-verdict proof))))
     (fail :build-model/unproven-jar
           (str "jar " (pr-str (when (map? proof) (:label proof))) " carries no ok record-proof verdict"
                " (vs.toolchain.release/prove-jar): refused, never taken as leaf facts")
           {:label (when (map? proof) (:label proof))}))
   (let [label (:label proof) caps (:caps proof) sha (:sha256 proof)]
     (when-not (and (string? label) (label? label))
       (fail :build-model/bad-jar-caps (str "jar proof names no valid :label: " (pr-str label))
             {:label label}))
     (when-not (and (string? sha) (= 64 (count sha)) (re-matches #"[0-9a-f]+" sha))
       (fail :build-model/unproven-jar (str "jar proof of " label " carries no sha256 of the jar it proved")
             {:label label}))
     (when-not (and (map? caps) (seq caps))
       (fail :build-model/bad-jar-caps (str "jar proof of " label " carries no per-sister :caps map")
             {:label label :caps caps}))
     (check-caps caps (str "jar " label))
     {:label label :caps (into {} (map (fn [[leg s]] [leg (set s)]) caps)) :sha256 sha
      :cap-verdict (select-keys (:cap-verdict proof) [:ok :records :modules])})))

(defn consumer-world
  "a consumer target's world {sister #{…}}: its own proven sets own ∪ the leaf sets of every jar
   label in deps, leg by leg (leaves: {label {sister #{…}}}). An unknown dep label is a hard error
   :build-model/unresolved-dep — a world is never computed over a missing leaf."
  [own leaves deps]
  (reduce (fn [w dep]
            (let [leaf (get leaves dep)]
              (when (nil? leaf)
                (fail :build-model/unresolved-dep (str "jar dep " dep " has no leaf caps (no jar ingested for it)")
                      {:dep dep}))
              (reduce (fn [w2 [leg s]] (update w2 leg (fn [x] (into (or x #{}) s)))) w leaf)))
          (into {} (map (fn [[leg s]] [leg (set s)]) (or own {})))
          deps))

(defn- leg-delta
  "{leg #{cap…}} of what b has and a lacks, legs with nothing left out"
  [a b]
  (into {} (keep (fn [[leg s]] (let [d (set (remove (set (get a leg #{})) s))] (when (seq d) [leg d]))) (or b {}))))

(defn lock-with-jar-deps
  "lock with the jar leaves ingested: leaves is a seq of jar-leaf results (re-proven jars); consumers is
   {consumer-label [jar-dep-label …]}. Each jar label's proven sets enter :caps and its digest and proof
   verdict :resolved {label {:jar-sha256 … :cap-verdict {:ok true …}}}; each consumer's :caps becomes
   consumer-world over its own current :caps (its proven sets) and its edges are recorded in :targets {label
   {:jar-deps […]}}. A leaf RE-INGESTED (its label already a jar leaf of lock) whose proven caps changed appends a
   :cap-changes row {:label :from-sha256 :to-sha256 :added {leg #{…}} :removed {leg #{…}} :why [:by]} (PLAN §11.3:
   a dependency update that widens it needs the consumer's own row); a WIDENING needs opts :why, else
   :build-model/unrecorded-widening naming the dependency and the capabilities."
  ([lock leaves consumers] (lock-with-jar-deps lock leaves consumers {}))
  ([lock leaves consumers opts]
   (let [lmap (into {} (map (fn [l] [(:label l) (:caps l)]) leaves))
         known (jar-leaf-labels lock)
         changes (vec (keep (fn [l]
                              (when (contains? known (:label l))
                                (let [old (get-in lock [:caps (:label l)])
                                      added (leg-delta old (:caps l))
                                      removed (leg-delta (:caps l) old)]
                                  (when (or (seq added) (seq removed))
                                    (when (and (seq added) (not (string? (:why opts))))
                                      (fail :build-model/unrecorded-widening
                                            (str "dependency " (:label l) " widens by "
                                                 (str/join ", " (sort (mapcat (fn [[_ s]] s) added)))
                                                 ": re-ingest with build-lock jars --why \"<reason>\" (a :cap-changes row)")
                                            {:label (:label l) :added added}))
                                    (cond-> {:label (:label l)
                                             :from-sha256 (get-in lock [:resolved (:label l) :jar-sha256])
                                             :to-sha256 (:sha256 l) :added added :removed removed
                                             :why (or (:why opts) "narrowed")}
                                      (string? (:by opts)) (assoc :by (:by opts)))))))
                            leaves))
         lock1 (reduce (fn [lk l]
                         (-> lk
                             (assoc-in [:caps (:label l)] (:caps l))
                             (assoc-in [:resolved (:label l)] {:jar-sha256 (:sha256 l) :cap-verdict (:cap-verdict l)})))
                       lock leaves)
         lock1 (if (seq changes) (assoc lock1 :cap-changes (into (vec (:cap-changes lock)) changes)) lock1)]
     (reduce (fn [lk [label deps]]
               (let [ds (vec (sort (distinct deps)))]
                 (-> lk
                     (assoc-in [:caps label] (consumer-world (get-in lock [:caps label]) lmap ds))
                     (assoc-in [:targets label :jar-deps] ds))))
             lock1 (sort-by key consumers)))))

(defn cap-change-problems
  "the consumer's :cap-changes rule between an old and a new lock (build-lock caps-diff): old's rows are a prefix
   of new's (append-only), and every jar leaf of both whose proven caps WIDEN from old to new has a new row
   {:label <it> :to-sha256 <its new :jar-sha256>} whose :added covers the widening. -> problem strings"
  [old new]
  (let [orows (vec (:cap-changes old)) nrows (vec (:cap-changes new))
        fresh (if (= orows (vec (take (count orows) nrows))) (drop (count orows) nrows) nil)]
    (vec (concat
          (when (nil? fresh) ["the :cap-changes rows of the old lock are not a prefix of the new lock's (append-only)"])
          (for [label (sort (filter (jar-leaf-labels old) (jar-leaf-labels new)))
                :let [added (leg-delta (get-in old [:caps label]) (get-in new [:caps label]))
                      sha (get-in new [:resolved label :jar-sha256])
                      row (some (fn [r] (when (and (= label (:label r)) (= sha (:to-sha256 r))) r)) (or fresh []))
                      uncovered (sort (for [[leg s] added c s :when (not (contains? (set (get-in row [:added leg])) c))] c))]
                :when (seq uncovered)]
            (str "dependency " label " widens by " (str/join ", " uncovered) " with no :cap-changes row for jar "
                 (when sha (subs sha 0 (min 16 (count sha)))) " — re-ingest with build-lock jars --why \"<reason>\""))))))

(defn jar-leaf-labels
  "the labels a lock carries as jar leaves (:resolved entries with :jar-sha256)"
  [lock]
  (set (keep (fn [[l r]] (when (and (map? r) (contains? r :jar-sha256)) l)) (:resolved lock))))

(defn lock-manifest-problems
  "bazel.lock.edn's :caps against the packaging manifest it was written from: one row per label/leg whose
   lock set differs from the expected set, or that one side lacks. The expected set is the manifest's
   proven set; for a consumer with :targets {label {:jar-deps […]}} it is that proven set ∪ its jar deps'
   leaf sets (consumer-world), and a jar leaf (jar-leaf-labels) is expected as the lock carries it — its
   re-proof is verify-lock's (:resolved :cap-verdict, and :jar-proofs when the caller re-proved the jars). Rows {:label :leg :problem
   :caps-mismatch|:missing-in-lock|:missing-in-manifest|:missing-jar-leaf :lock […] :proven […]};
   empty is a pass."
  [lock manifest]
  (let [lc (or (:caps lock) {})
        leaf-labels (jar-leaf-labels lock)
        leaves (into {} (map (fn [l] [l (get lc l {})]) leaf-labels))
        mc0 (manifest-caps manifest)
        missing (vec (for [[label t] (sort-by key (or (:targets lock) {}))
                           dep (or (:jar-deps t) [])
                           :when (not (contains? leaf-labels dep))]
                       {:label label :leg nil :problem :missing-jar-leaf :lock [] :proven [] :dep dep}))
        mc (merge (into {} (map (fn [[label own]]
                                  (let [deps (filter (fn [d] (contains? leaf-labels d))
                                                     (get-in lock [:targets label :jar-deps]))]
                                    [label (if (seq deps) (consumer-world own leaves deps) own)]))
                                mc0))
                  leaves)
        labels (by-str (distinct (concat (keys lc) (keys mc))))]
    (vec (concat
          missing
          (for [label labels
                leg (by-str (distinct (concat (keys (get lc label)) (keys (get mc label)))))
                :let [l (get-in lc [label leg]) m (get-in mc [label leg])
                      problem (cond (nil? l) :missing-in-lock
                                    (nil? m) :missing-in-manifest
                                    (not= (set l) (set m)) :caps-mismatch
                                    :else nil)]
                :when problem]
            {:label label :leg leg :problem problem
             :lock (sorted-strs (or l #{})) :proven (sorted-strs (or m #{}))})))))

(defn jar-proof-problems
  "G8 over a lock's jar leaves -> problem strings: every leaf's :resolved row must carry an ok
   :cap-verdict (it was ingested re-proven, never as caps.edn leaf facts); with jar-proofs ({label
   proof-or-{:error msg}}, computed by the caller that read the jars — build-lock verify, through
   vs.toolchain.release/prove-jar) each leaf must re-prove now, to the lock's :jar-sha256 and :caps.
   jar-proofs nil: only the recorded verdicts are checked."
  [lock jar-proofs]
  (let [norm (fn [m] (into {} (map (fn [[k s]] [k (set s)]) (or m {}))))]
    (vec (mapcat
          (fn [label]
            (let [row (get-in lock [:resolved label])
                  p (when jar-proofs (get jar-proofs label))]
              (concat
               (when-not (true? (get-in row [:cap-verdict :ok]))
                 [(str "jar leaf " label " carries no ok record-proof verdict (:resolved :cap-verdict)"
                       " — re-ingest with `build-lock jars` (release-model G8)")])
               (when jar-proofs
                 (cond
                   (nil? p) [(str "jar leaf " label " was not re-proven: no jar file at its :resolved :jar")]
                   (:error p) [(str "jar leaf " label " REFUSED on re-proof: " (:error p))]
                   :else
                   (concat
                    (when-not (= (:sha256 p) (:jar-sha256 row))
                      [(str "jar leaf " label " jar sha256 " (:sha256 p) " is not the lock's " (:jar-sha256 row))])
                    (when-not (= (norm (:caps p)) (norm (get-in lock [:caps label])))
                      [(str "jar leaf " label " re-proves caps " (render-edn (norm (:caps p)))
                            ", not the lock's " (render-edn (norm (get-in lock [:caps label]))))])))))))
          (sort (jar-leaf-labels lock))))))

(defn verify-lock
  "check-build-lock's verification, pure over the texts a root carries (nil when the file is absent):
   {:lock-text bazel.lock.edn · :config-text bazel.vs.edn · :census-text build/census.edn ·
    :manifest-text caps.proof.edn · :module-digests {rel-path sha256-or-nil}} -> a vector of problem
   strings, empty on PASS. Checks: (1) the lock is the canonical text of its own data; (2) against sources:
   :generated-digest is the sha256 of build/census.edn, else of bazel.vs.edn; (3) against the manifest:
   :caps equals the manifest's proven sets leg for leg, and each manifest module still has its recorded
   digest (a shared-runtime leg: its :runtime module), and no shared-runtime row stands on an OBSERVED set
   (John's ruling 2026-11-29 6:04 PM ET: proven is the runtime's full import reach), and none has a :status
   other than :proven (:unproven — spawn grant not enforced while the ceiling exceeds the budget; :over-grant —
   grant wider than the budget: never passing, John 6:24 PM ET + Coordinator 6:15 PM ET); (4) every :caps name is a registry name; (5) D2 program gate: no program leg's :caps widens past
   its declared budget (each problem names the capability); (6) G8: every jar leaf was ingested re-proven, and
   re-proves now when :jar-proofs {label proof-or-{:error msg}} is given (jar-proof-problems)."
  [{:keys [lock-text config-text census-text manifest-text module-digests jar-proofs]}]
  (if (nil? lock-text)
    ["no bazel.lock.edn"]
    (let [lock (read-lock lock-text)
          config (when config-text (read-config config-text))
          manifest (when manifest-text (read-string manifest-text))
          source-text (or census-text config-text)
          src-name (if census-text "build/census.edn" "bazel.vs.edn")]
      (vec
       (concat
        (when-not (= lock-text (lock->text lock))
          ["bazel.lock.edn is not the canonical text of its data (hand-edited?)"])
        (when (and source-text (not= (:generated-digest lock) (sha/hex source-text)))
          [(str ":generated-digest " (:generated-digest lock) " is not the sha256 of " src-name
                " (" (sha/hex source-text) ")")])
        (when manifest
          (concat
           (map (fn [p] (if (= :missing-jar-leaf (:problem p))
                          (str "caps " (:label p) " jar dep " (:dep p) " has no jar leaf in the lock (:resolved :jar-sha256) — ingest its jar (lock-with-jar-deps)")
                          (str "caps " (:label p) " " (:leg p) " " (name (:problem p))
                               " — lock " (pr-str (:lock p)) " vs proven " (pr-str (:proven p)))))
                (lock-manifest-problems lock manifest))
           (for [[label legs] (sort-by key manifest)
                 [leg row] (by-str legs)
                 :when (and (some? (:status row)) (not= :proven (:status row)))]
             (proof/unproven-line label leg (:runtime-sha256 row) (:runtime-excess row) row))
           (for [[label legs] (sort-by key manifest)
                 [leg row] (by-str legs)
                 :when (= :observed (:proof row))]
             (str "caps " label " " leg " recorded on its OBSERVED set on shared runtime sha256 " (:digest row)
                  " — superseded: proven is the runtime's full import reach (ruling 2026-11-29 6:04 PM ET);"
                  " re-run build-proof --package"))
           (for [[label legs] (sort-by key manifest)
                 [leg row] (by-str legs)
                 :let [mod (or (:module row) (:runtime row)) have (get module-digests mod ::absent)]
                 :when (and (not= have ::absent) (some? have) (not= have (:digest row)))]
             (str "module " mod " of " label " " leg " has digest " have
                  ", the manifest recorded " (:digest row) " — re-run build-proof --package"))))
        (jar-proof-problems lock jar-proofs)
        (map (fn [p] (str (if (= :program-over-budget (:problem p))
                            (str "D2 program gate: " (:label p) " leg " (:leg p) " :caps widens past its declared budget with " (:capability p))
                            (str "unknown capability " (:capability p) " in :caps of " (:label p) " " (:leg p)))))
             (lock-caps-problems (or config {}) (or (:caps lock) {}))))))))
