(ns vs.toolchain.build-gen
  "vs.toolchain.build-gen — the target generator (Bazel build-out W1-C; IMPL-PLAN §3.1, §5 W1-C):
   walk a project's :paths, read each source file's ns form (require lists and #? reader-conditional
   features), and emit one target per namespace:

     {:label \"//src/vs/net:vs.net.broker\" :ns vs.net.broker :srcs [\"src/vs/net/broker.vs\"]
      :deps [\"//src/vs:vs.host\" …] :sisters [:vs] :unit :ns}

   :label is //<dir>:<ns-name> for the file's directory; :deps are the labels of the requires that
   resolve to a walked namespace (unresolved requires — clojure.*, the vendored eve tree, sisters'
   own surfaces — are not targets and stay out of :deps; the raw require list is kept on the target
   as :requires so nothing is silently dropped); :sisters is the per-sister applicability: a
   namespace with no #? in its ns form applies to every sister the project names, one with #?
   applies to the sisters its features name (:clj, :cljs, :vs, :lpy, :cljr, :jank; :default means
   every sister). :unit defaults to :ns (the granularity dial, IMPL-PLAN §3.3).

   bazel.vs.edn's :targets are overrides only (§3.1): an override merges over the generated target
   of the same :label, its keys winning; an override naming a label the generator cannot see is an
   error (ex-info {:type :build-gen/unknown-override}), never a silent extra target.

   The ns form is read by the small reader below, not by read-string: it must survive #?/#?@,
   metadata and prefix lists without evaluating anything, and a source tree is not trusted input
   for the full reader. Rendering is canonical — targets sorted by label, deps and sisters sorted,
   one target a line — so regeneration over an unchanged tree is byte-stable.

   read-string here is the language's (excluded from THE DEFAULT CORE's refer): the small reader hands it one token or
   one string literal's slice, and a char literal's token can be empty and a literal at the end of a text unclosed —
   the language's reader answers those, cohost.core's throws (MEASURED 2026-12-05 on the default core: `build-gen /`
   -> 'EOF while reading string'; an empty token -> 'EOF while reading')."
  {:vs/lang true}
  (:refer-clojure :exclude [read-string])
  (:require [clojure.string :as str]
            [vs.toolchain.session :as session]
            [vs.toolchain.sha256 :as sha]))

;; ── a small reader for ns forms ─────────────────────────────────────────────────────────────

(def ^:private discard-marker ::discard)

(defn- ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 44)))

(defn- delim? [c] (or (ws? c) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125)
                      (= c 34) (= c 59)))

(defn- skip-ws
  "The first index >= i in s that is not whitespace or inside a ;-comment."
  [s i]
  (loop [i i]
    (cond
      (>= i (.-length s)) i
      (= (.charCodeAt s i) 59) (let [e (__vs-rt-str-find s "\n" i)] (if e (recur (inc e)) (.-length s)))
      (ws? (.charCodeAt s i)) (recur (inc i))
      :else i)))

(defn- read-token
  "[value next-index] for the atom token starting at i: a keyword, symbol or number via read-string."
  [s i]
  (let [j (loop [j i] (if (or (>= j (.-length s)) (delim? (.charCodeAt s j))) j (recur (inc j))))]
    [(read-string (.slice s i j)) j]))

(defn- read-string-literal
  "[value next-index] for the string literal whose opening quote is at i (escapes via read-string)."
  [s i]
  (let [j (loop [j (inc i)]
            (cond
              (>= j (.-length s)) j
              (= (.charCodeAt s j) 92) (recur (+ j 2))
              (= (.charCodeAt s j) 34) (inc j)
              :else (recur (inc j))))]
    [(read-string (.slice s i j)) j]))

(declare read-form)

(defn- read-collection
  "[vector next-index] for the collection opening at i: (), [] and {} all read as vectors of their
   forms (the ns-form walk needs shape, not collection types); discarded (#_) forms drop out."
  [s i]
  (let [close (case (.charCodeAt s i) 40 41 91 93 123 125)]
    (loop [j (inc i) acc []]
      (let [j (skip-ws s j)]
        (cond
          (>= j (.-length s)) [acc j]
          (= (.charCodeAt s j) close) [acc (inc j)]
          :else (let [[v j2] (read-form s j)]
                  (if (= v discard-marker)
                    (recur j2 acc)
                    (recur j2 (conj acc v)))))))))

(defn- read-form
  "[value next-index] for the form starting at or after i. Prefixes: ^meta is dropped (the form
   after it is the value), ' ` ~ ~@ deref @ are transparent, #_ discards, #? reads as
   [:reader-cond feature form …], #() and other # dispatch read as their following collection."
  [s i]
  (let [i (skip-ws s i)]
    (if (>= i (.-length s))
      [nil i]
      (let [c (.charCodeAt s i)]
        (cond
          (or (= c 40) (= c 91) (= c 123)) (read-collection s i)
          (= c 34) (read-string-literal s i)
          (= c 94) (let [[_ j] (read-form s (inc i))] (read-form s j))
          (or (= c 39) (= c 96) (= c 126) (= c 64))
          (let [j (if (and (= c 126) (< (inc i) (.-length s)) (= (.charCodeAt s (inc i)) 64)) (+ i 2) (inc i))]
            (read-form s j))
          (= c 92) ;; a character literal: \a, \newline, \u0041 — the token after the backslash
          (let [[_ j] (read-token s (inc i))] [(str "\\") j])
          (= c 35)
          (cond
            (and (< (inc i) (.-length s)) (= (.charCodeAt s (inc i)) 95))
            (let [[_ j] (read-form s (+ i 2))] [discard-marker j])
            (and (< (inc i) (.-length s)) (= (.charCodeAt s (inc i)) 63))
            (let [j (if (and (< (+ i 2) (.-length s)) (= (.charCodeAt s (+ i 2)) 64)) (+ i 3) (+ i 2))
                  [v j2] (read-form s j)]
              [(into [:reader-cond] (if (vector? v) v [v])) j2])
            :else (read-form s (inc i)))
          :else (read-token s i))))))

(defn ns-form-text
  "The balanced text of the first (ns …) form in s, or nil when there is none."
  [s]
  (let [i (__vs-rt-str-find s "(ns " 0)]
    (when i
      (let [[_ j] (read-form s i)] (.slice s i j)))))

;; ── the ns-form walk ────────────────────────────────────────────────────────────────────────

(defn- collect-features
  "Every reader-conditional feature named anywhere in a parsed form, as a set of keywords."
  [form]
  (cond
    (vector? form)
    (if (= (first form) :reader-cond)
      (into (set (filter keyword? (take-nth 2 (rest form))))
            (mapcat collect-features (rest form)))
      (into #{} (mapcat collect-features form)))
    :else #{}))

(defn- require-libs-in
  "The lib symbols named by one :require entry: a bare symbol, a [lib & opts] vector, or a
   prefix list (prefix [sub & opts] sub …) expanded to prefix.sub symbols."
  [entry]
  (cond
    (symbol? entry) [entry]
    (vector? entry)
    (cond
      (empty? entry) []
      (= (first entry) :reader-cond) (mapcat require-libs-in (take-nth 2 (drop 2 entry))) ;; forms sit at even indices >= 2
      (symbol? (first entry))
      (if (and (> (count entry) 1) (or (vector? (second entry)) (symbol? (second entry)))
               (not (keyword? (second entry))))
        ;; prefix list: first is the prefix, the rest are sub entries
        (mapcat (fn [sub]
                  (cond
                    (symbol? sub) [(symbol (str (first entry) "." sub))]
                    (vector? sub) [(symbol (str (first entry) "." (first sub)))]
                    :else []))
                (rest entry))
        [(first entry)])
      :else (mapcat require-libs-in entry))
    :else []))

(defn parse-ns
  "The ns form of a source text as {:name <sym> :requires [<lib sym> …] :features #{<kw> …}},
   or nil when the text carries no (ns …) form."
  [text]
  (when-let [form-text (ns-form-text text)]
    (let [[form _] (read-form form-text 0)
          clauses (filter #(and (vector? %) (keyword? (first %))) form)
          requires (vec (distinct
                         (mapcat (fn [clause]
                                   (if (contains? #{:require :require-macros} (first clause))
                                     (mapcat require-libs-in (rest clause))
                                     []))
                                 clauses)))]
      {:name (second form)
       :requires requires
       :features (collect-features form)})))

;; ── targets ─────────────────────────────────────────────────────────────────────────────

(def feature->sister
  "Reader-conditional feature -> the sister it names. An unlisted feature names no sister here."
  {:clj :clj :cljs :cljs :vs :vs :lpy :lpy :cljr :cljr :jank :jank :default :default})

(defn applicable-sisters
  "The sisters a namespace applies to: no features -> every project sister; features -> the
   sisters they name (:default -> every project sister)."
  [features project-sisters]
  (if (empty? features)
    (vec (sort project-sisters))
    (let [named (set (keep feature->sister features))]
      (if (contains? named :default)
        (vec (sort project-sisters))
        (vec (sort (filter named project-sisters)))))))

(defn label-for
  "The target label for a namespace in a file: //<dir>:<ns-name> (//:<ns-name> at the root)."
  [path ns-name]
  (let [i (str/last-index-of path "/")]
    (if i
      (str "//" (subs path 0 i) ":" ns-name)
      (str "//:" ns-name))))

(defn generate-targets
  "One target per namespace over files — a vector of {:path <root-relative> :text <source>} —
   for the project's sisters (a collection of keywords). Deps resolve against the walked
   namespaces only. Targets are sorted by label; deps and sisters are sorted vectors."
  [files sisters]
  (let [parsed (keep (fn [{:keys [path text]}]
                       (when-let [p (parse-ns text)]
                         (assoc p :path path)))
                     files)
        by-ns (into {} (map (fn [p] [(:name p) (label-for (:path p) (:name p))]) parsed))]
    (vec
     (sort-by :label
              (map (fn [p]
                     {:label (label-for (:path p) (:name p))
                      :ns (:name p)
                      :srcs [(:path p)]
                      :deps (vec (sort (distinct (keep by-ns (:requires p)))))
                      :requires (vec (sort-by str (:requires p)))
                      :sisters (applicable-sisters (:features p) sisters)
                      :features (vec (sort (:features p)))
                      :unit :ns})
                   parsed)))))

(defn leg-target?
  "A bazel.vs.edn :targets entry that DECLARES a sister-leg target (§3.1, Wave 4): its :rule names a
   non-VS rule (glojure_program, teavm_library, basilisp_library, jank_library …). Its sources are
   Go/Java/Python/C++, which the ns walk never reads, so it is not an override of a generated
   target; it is a declared one, named by its explicit :rule. A VS rule (vs_*) or no :rule at all
   is an override."
  [o]
  (let [r (:rule o)]
    (and (some? r) (not (str/starts-with? (name r) "vs_")))))

(defn merge-overrides
  "Merge bazel.vs.edn's :targets overrides over generated targets: an override's keys win on
   the target of the same :label. An override naming an unseen label is an error. Declared
   sister-leg targets (leg-target?) are not overrides of the ns walk and are skipped here;
   generate-project reports them under :legs."
  [targets all-overrides]
  (let [by-label (into {} (map (fn [t] [(:label t) t]) targets))
        overrides (vec (remove (fn [o] (and (leg-target? o) (not (contains? by-label (:label o)))))
                               all-overrides))]
    (doseq [o overrides]
      (when-not (contains? by-label (:label o))
        (throw (ex-info (str "build-gen: override names a target the generator cannot see: "
                             (:label o))
                        {:type :build-gen/unknown-override :label (:label o)}))))
    (vec (sort-by :label
                  (vals (reduce (fn [m o] (update m (:label o) merge o)) by-label overrides))))))

;; ── rendering ───────────────────────────────────────────────────────────────────────────

(defn render-targets
  "The canonical build/targets.edn text for targets, stamped with the digests of the inputs it
   was generated from ({:census <hex|\"none\"> :bazel-vs-edn <hex|\"none\">})."
  [targets {:keys [census bazel-vs-edn]}]
  (str ";; build/targets.edn — generated by toolchain/build-gen.vs (vs.toolchain.build-gen); do not edit.\n"
       ";; census-digest: " (or census "none") "\n"
       ";; bazel-vs-edn-digest: " (or bazel-vs-edn "none") "\n"
       "{:targets\n ["
       (str/join "\n  " (map pr-str targets))
       "]}\n"))

;; ── the project walk ────────────────────────────────────────────────────────────────────

(def source-extensions #{"vs" "cljc" "clj" "cljs"})

(defn- extension [name] (let [i (str/last-index-of name ".")] (when i (subs name (inc i)))))

(defn- files-under
  "Every source file under the root-relative dir, as root-relative paths, sorted — through
   vs.toolchain.session's WASI arms, as the census walk does. A :paths entry naming a source file is that file."
  [root dir]
  (if-not (session/dir? (str root "/" dir))
    (when (and (session/exists? (str root "/" dir)) (contains? source-extensions (extension dir))) [dir])
    (loop [entries (sort (session/list-dir (str root "/" dir))) acc []]
      (if (empty? entries)
        acc
        (let [name (first entries)
              path (str dir "/" name)
              full (str root "/" path)]
          (cond
            (session/dir? full) (recur (rest entries) (into acc (files-under root path)))
            (and (session/exists? full) (contains? source-extensions (extension name)))
            (recur (rest entries) (conj acc path))
            :else (recur (rest entries) acc)))))))

(defn- read-or-nil [path] (try (slurp path) (catch Exception _ nil)))

(defn project-config
  "The project's build description at root: bazel.vs.edn when present, read as data.
   {:paths […] :sisters […] :overrides […]} — :paths defaults to [\"src\"], :sisters to the
   :sisters map's keys (default [:vs])."
  [root]
  (let [text (read-or-nil (str root "/bazel.vs.edn"))
        edn (when text (read-string text))]
    {:paths (vec (or (:paths edn) ["src"]))
     :sisters (vec (or (when (:sisters edn) (sort (keys (:sisters edn)))) [:vs]))
     :overrides (vec (:targets edn))}))

(defn generate-project
  "Generate root's targets: walk its :paths, generate, merge its bazel.vs.edn overrides.
   Returns {:targets […] :legs […] :config {…} :census-digest <hex|nil> :bazel-digest <hex|nil>};
   :legs are the declared sister-leg targets (leg-target?), sorted by label, as written."
  [root]
  (let [config (project-config root)
        files (mapcat (fn [dir] (files-under root dir)) (:paths config))
        inputs (mapv (fn [path] {:path path :text (or (read-or-nil (str root "/" path)) "")})
                     (sort files))
        targets (merge-overrides (generate-targets inputs (:sisters config))
                                 (:overrides config))
        census-text (read-or-nil (str root "/build/census.edn"))
        bazel-text (read-or-nil (str root "/bazel.vs.edn"))]
    {:targets targets
     :legs (vec (sort-by :label (filter (fn [o] (and (leg-target? o)
                                                     (not (some (fn [t] (= (:label t) (:label o))) targets))))
                                        (:overrides config))))
     :config config
     :census-digest (when census-text (sha/hex census-text))
     :bazel-digest (when bazel-text (sha/hex bazel-text))}))

(defn project-targets-text
  "The canonical build/targets.edn text for the project at root."
  [root]
  (let [g (generate-project root)]
    (render-targets (:targets g) {:census (:census-digest g) :bazel-vs-edn (:bazel-digest g)})))

(defn fresh?
  "True when root's checked-in build/targets.edn is byte-identical to a fresh generation."
  [root]
  (let [existing (read-or-nil (str root "/build/targets.edn"))]
    (and (some? existing) (= existing (project-targets-text root)))))
