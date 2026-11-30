(ns rvs.tagger
  "rvs.tagger — the VS leg's Layer-1 capability tagger (IMPL-PLAN §3.6 Layer 1, §3.7 caps.edn), run by vs_library's
   worker on every action. Input: a namespace's source text. Output: the capability set the namespace may reach —
   its INFERRED set — in vs.cap's registry vocabulary, with evidence (which source symbol named each capability).

   How: the source is read as data (reader conditionals PRESERVED and every branch walked, so a .cljc is tagged for
   all its platforms at once — Layer 1 errs wide, inferred ⊇ proven). The ns form gives aliases, refers and imports;
   every symbol in the file is resolved through them; required namespaces, imported classes and resolved symbols
   are looked up in rvs.tags-vs (ns-table, sym-table). Frame families expand through vs.toolchain.build-proof's
   frame-caps — the table Layer 2 proves with — so the drift rule (proven ⊆ inferred) compares like with like.

   caps.edn (§3.7): per-namespace per-leg {:inferred :proven}, the consumer-ingestion LEAF FACTS (each direct dep's
   caps.edn :aggregate-world, read as declared facts — a dep's caps are never recomputed from its source), the
   aggregate world (own inferred ∪ every leaf fact), and the analyzers (Layer 1: this tagger + the table's digest;
   Layer 2: nil — the VS leg's artifact is still the session-install stub, there is no wasm to prove yet, so
   :proven stays #{} and :caps/status says :layer1).

   Pure functions over text and data; no file reads (the worker passes the text). New namespace: no records."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.toolchain.build-proof :as bp]
            [vs.toolchain.build-keys :as bk]
            [rvs.tags-vs :as tv]))

;; ── the table ──────────────────────────────────────────────────────────────────────────────────────────────

(defn expand-cap
  "one table name -> its registry names: a registry name (has a colon) is itself; else a frame family's set; nil
   when it is neither"
  [n]
  (cond (str/includes? n ":") (when (contains? cap/capabilities n) #{n})
        :else (get bp/frame-caps n)))

(defn table-problems
  "every table value that names neither a registry name nor a frame family: [[table key name] …], sorted"
  ([] (table-problems {:ns-table tv/ns-table :sym-table tv/sym-table}))
  ([tables]
   (vec (sort-by str (for [[t m] tables [k vs] m n vs :when (nil? (expand-cap n))] [t k n])))))

(defn check-table!
  "the tables, refused with ex-info {:bad [[table key name] …]} when any value is not a capability"
  ([] (check-table! {:ns-table tv/ns-table :sym-table tv/sym-table}))
  ([tables]
   (let [bad (table-problems tables)]
     (when (seq bad)
       (throw (ex-info (str "rvs.tags-vs: not a capability: " (str/join ", " (map pr-str bad))) {:bad bad})))
     tables)))

(def table-digest
  "sha256 of the canonical EDN of the tag tables — the Layer-1 analyzer version caps.edn names"
  (bk/bytes-digest (bk/canonical-edn {:ns-table tv/ns-table :sym-table tv/sym-table :java-lang tv/java-lang})))

(defn- table-caps [names] (into #{} (mapcat expand-cap names)))

(defn lookup-ns
  "a namespace or class name -> the ns-table names that match it (exact key, or a key ending in \".\" it starts with)"
  [nm]
  (vec (sort (distinct (mapcat (fn [[k v]] (when (if (str/ends-with? k ".") (str/starts-with? nm k) (= nm k)) v))
                               tv/ns-table)))))

(defn lookup-sym
  "a resolved \"ns/name\" -> the sym-table names that match it (exact key, or a key ending in \"*\" it starts with)"
  [full]
  (vec (sort (distinct (mapcat (fn [[k v]] (when (if (str/ends-with? k "*")
                                                  (str/starts-with? full (subs k 0 (dec (count k))))
                                                  (= full k))
                                              v))
                               tv/sym-table)))))

;; ── reading ────────────────────────────────────────────────────────────────────────────────────────────────

(defn read-forms
  "source text -> its top-level forms, reader conditionals preserved. Unreadable text throws ex-info
   {:rvs/tagger :unreadable}"
  [text]
  (try (read-string {:read-cond :preserve} (str "[" text "\n]"))
       (catch Exception e
         (throw (ex-info (str "tagger: source is not readable: " (ex-message e)) {:rvs/tagger :unreadable})))))

(defn- rc-branches
  "a reader conditional's forms, every platform's branch (a splice's vector contributes its elements)"
  [rc]
  (let [fs (take-nth 2 (rest (seq (:form rc))))]
    (if (:splicing? rc) (mapcat seq fs) fs)))

(defn- kids [x]
  (cond (reader-conditional? x) (rc-branches x)
        (map? x) (mapcat identity x)
        (coll? x) (seq x)
        :else nil))

(defn- branchy? [x] (or (reader-conditional? x) (coll? x)))

(defn all-symbols
  "every symbol anywhere in forms, every reader-conditional branch included"
  [forms]
  (filter symbol? (tree-seq branchy? kids forms)))

(defn- flat
  "a form with its reader conditionals replaced by all their branches (a list of alternatives, spliced)"
  [x]
  (cond (reader-conditional? x) (mapcat (fn [b] (let [f (flat b)] (if (sequential? f) f [f]))) (rc-branches x))
        (vector? x) (vec (mapcat (fn [y] (if (reader-conditional? y) (flat y) [(flat y)])) x))
        (seq? x) (apply list (mapcat (fn [y] (if (reader-conditional? y) (flat y) [(flat y)])) x))
        :else x))

;; ── the ns form ────────────────────────────────────────────────────────────────────────────────────────────

(defn- libspec
  "one :require/:use libspec -> [{:lib \"ns\" :as \"alias\" :refer [names] :all bool} …] (prefix lists expanded)"
  [spec]
  (cond (symbol? spec) [{:lib (str spec)}]
        (vector? spec)
        (let [lib (first spec) opts (apply hash-map (rest (if (odd? (count spec)) spec (butlast spec))))]
          (if (and (symbol? lib) (or (empty? (rest spec)) (keyword? (second spec))))
            [{:lib (str lib) :as (some-> (:as opts) str)
              :refer (if (sequential? (:refer opts)) (mapv str (:refer opts)) [])
              :all (= :all (:refer opts))}]
            ;; a prefix list in vector form: [prefix suffix …]
            (vec (mapcat (fn [s] (map #(update % :lib (fn [l] (str lib "." l))) (libspec s))) (rest spec)))))
        (seq? spec)
        (let [prefix (first spec)]
          (vec (mapcat (fn [s] (map #(update % :lib (fn [l] (str prefix "." l))) (libspec s))) (rest spec))))
        :else []))

(defn- importspec
  "one :import spec -> {short-name full-class}"
  [spec]
  (cond (symbol? spec) (let [s (str spec) i (str/last-index-of s ".")]
                         {(if (nil? i) s (subs s (inc i))) s})
        (sequential? spec) (let [pkg (str (first spec))]
                             (into {} (map (fn [c] [(str c) (str pkg "." c)]) (rest spec))))
        :else {}))

(defn ns-info
  "the ns form of forms -> {:ns \"name\" :libs [libspec …] :aliases {alias lib} :refers {name lib} :imports
   {short full}}; a file without an ns form is namespace user with nothing required"
  [forms]
  (let [nsf (first (filter (fn [f] (and (seq? f) (= 'ns (first f)))) forms))
        nsf (when nsf (flat nsf))
        clauses (filter seq? (drop 2 nsf))
        libs (vec (mapcat (fn [c] (when (contains? #{:require :use :require-macros} (first c))
                                    (mapcat libspec (rest c))))
                          clauses))
        imports (apply merge {} (mapcat (fn [c] (when (= :import (first c)) (map importspec (rest c)))) clauses))]
    {:ns (if nsf (str (second nsf)) "user")
     :libs libs
     :aliases (into {} (keep (fn [l] (when (:as l) [(:as l) (:lib l)])) libs))
     :refers (into {} (mapcat (fn [l] (map (fn [r] [r (:lib l)]) (:refer l))) libs))
     :imports imports}))

;; ── resolving and tagging ──────────────────────────────────────────────────────────────────────────────────

(defn- class-name
  "a namespace part that names a class -> its full name (imported, java.lang short name, or already dotted)"
  [info n]
  (cond (contains? (:imports info) n) (get (:imports info) n)
        (contains? tv/java-lang n) (str "java.lang." n)
        :else n))

(defn resolve-sym
  "a symbol -> [\"resolved/name\" or \"class.Name\" …] the tables are asked about (a constructor's trailing dot
   dropped; an unqualified name also as clojure.core's)"
  [info s]
  (let [nsp (namespace s)
        nm (let [n (name s)] (if (and (str/ends-with? n ".") (> (count n) 1)) (subs n 0 (dec (count n))) n))]
    (cond
      (= nsp "js") [(str "js/" nm)]
      nsp (let [r (or (get (:aliases info) nsp) (class-name info nsp))] [(str r "/" nm) r])
      (contains? (:refers info) nm) [(str (get (:refers info) nm) "/" nm)]
      (str/includes? nm ".") [(class-name info nm)]
      (contains? (:imports info) nm) [(get (:imports info) nm)]
      (contains? tv/java-lang nm) [(str "java.lang." nm)]
      :else [(str "clojure.core/" nm)])))

(defn- hits
  "a resolved name -> the table names it hits (sym-table on \"a/b\", ns-table on the namespace or class)"
  [r]
  (if (str/includes? r "/")
    (lookup-sym r)
    (lookup-ns r)))

(defn tag-forms
  "forms -> {:ns \"name\" :inferred #{registry names} :evidence {registry-name [source-token …]}}"
  [forms]
  (let [info (ns-info forms)
        from-libs (for [l (:libs info) n (lookup-ns (:lib l))] [n (str "require " (:lib l))])
        from-imports (for [[_ full] (:imports info) n (lookup-ns full)] [n (str "import " full)])
        body (remove (fn [f] (and (seq? f) (= 'ns (first f)))) forms)
        from-syms (for [s (distinct (all-symbols body)) r (resolve-sym info s) n (hits r)] [n (str s)])
        rows (for [[n tok] (concat from-libs from-imports from-syms) c (expand-cap n)] [c tok])
        evidence (reduce (fn [m [c tok]] (update m c (fnil conj #{}) tok)) {} rows)]
    {:ns (:ns info)
     :inferred (set (keys evidence))
     :evidence (into (sorted-map) (map (fn [[c toks]] [c (vec (sort toks))]) evidence))}))

(defn tag-source
  "source text -> tag-forms of it"
  [text]
  (tag-forms (read-forms text)))

(defn tag-sources
  "several source texts of one target -> one tag (their union; the ns of the first)"
  [texts]
  (let [ts (map tag-source texts)]
    {:ns (:ns (first ts))
     :inferred (reduce into #{} (map :inferred ts))
     :evidence (apply merge-with (fn [a b] (vec (sort (distinct (concat a b))))) (sorted-map) (map :evidence ts))}))

;; ── caps.edn ───────────────────────────────────────────────────────────────────────────────────────────────

(defn read-leaf-facts
  "dep caps.edn texts -> {dep-label aggregate-world}: a dep's caps enter as DECLARED leaf facts (§3.7), its
   :aggregate-world as written. A text that is not a caps manifest throws ex-info {:rvs/tagger :bad-leaf-fact}"
  [texts]
  (into (sorted-map)
        (map (fn [t]
               (let [m (try (read-string t) (catch Exception _ nil))]
                 (when-not (and (map? m) (= 1 (:vs/manifest m)) (string? (:label m)) (set? (:aggregate-world m)))
                   (throw (ex-info "tagger: a dep caps manifest is not a §3.7 caps.edn" {:rvs/tagger :bad-leaf-fact})))
                 [(:label m) (:aggregate-world m)]))
             texts)))

(defn caps-manifest
  "the §3.7 caps.edn map for one target's VS leg"
  [label tag leaf-facts]
  (check-table!)
  {:vs/manifest 1
   :label label
   :caps/status :layer1
   :namespaces {(:ns tag) {:vs {:inferred (:inferred tag) :proven #{} :evidence (:evidence tag)}}}
   :leaf-facts leaf-facts
   :aggregate-world (reduce into (:inferred tag) (vals leaf-facts))
   :analyzers {:layer1 {:id "rvs.tagger" :table-digest table-digest} :layer2 nil}})
