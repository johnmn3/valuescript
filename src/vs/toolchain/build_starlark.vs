(ns vs.toolchain.build-starlark
  "vs.toolchain.build-starlark — the Starlark generator (Bazel build-out W3-B, PREP; sibling of
   W1-C's vs.toolchain.build-gen): from a project's build model — its bazel.vs.edn config and the
   targets build-gen generates over its :paths — emit the Starlark tree engine A consumes:

     <pkg>/BUILD.bazel           one per package (the directory part of a target's //<dir>:<ns>
                                 label), one rule call per target, targets sorted by name
     build/starlark/deps_bridge.bzl   the @deps bridge input: every require no walked namespace
                                 resolves (the libs the deps map must supply), sorted, per target
     build/starlark.manifest     one line per generated file: <sha256> <path>, sorted by path —
                                 the Starlark half of the check-build-gen-fresh gate reads it

   Determinism: every collection is sorted before it is rendered, rendering is canonical (one
   attribute a line, lists one element a line, a trailing comma on each), and a BUILD file carries
   no global digest — so the same model renders a byte-identical tree, and a change to one
   target's model changes exactly its package's BUILD file (plus the manifest line naming it, and
   the bridge file when its external requires change).

   SEAM (W1-A): the model is read through model-from-config below — W1-C's project-config +
   generate-project — until W1-A's build_model lands; then model-from-config is re-pointed at it.

   SEAM (IMPL-PLAN §3.5, UNVERIFIED): the plan text naming the rules_vs call-site shapes and the
   @deps bridge format was unreachable from this seat (not in the repo at db4f8f98 or any
   bazel branch). call-shape and bridge-text are the only two places that encode those shapes;
   their current values are placeholders to be reconciled against §3.5, nothing else depends on
   them. No records for this namespace (W0-B ruling: a new namespace carries source + test only)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-gen :as gen]
            [vs.toolchain.session :as session]
            [vs.toolchain.sha256 :as sha]))

;; ── Starlark literals ───────────────────────────────────────────────────────────────────────

(defn starlark-str
  "The Starlark string literal for s: double-quoted, with \\ \" and newline/tab/CR escaped."
  [s]
  (let [s (str s)
        n (count s)]
    (loop [i 0 start 0 acc []]
      (if (>= i n)
        (str "\"" (apply str (conj acc (subs s start n))) "\"")
        (let [c (.charCodeAt s i)
              esc (cond (= c 92) "\\\\" (= c 34) "\\\"" (= c 10) "\\n" (= c 9) "\\t" (= c 13) "\\r"
                        :else nil)]
          (if esc
            (recur (inc i) (inc i) (conj acc (subs s start i) esc))
            (recur (inc i) start acc)))))))

(defn starlark-list
  "The Starlark list literal for the strings xs, at indent (a string of spaces): [] when empty,
   one element on one line, else one element a line with a trailing comma (buildifier's shape)."
  [xs indent]
  (cond
    (empty? xs) "[]"
    (= 1 (count xs)) (str "[" (starlark-str (first xs)) "]")
    :else (str "[\n"
               (apply str (map (fn [x] (str indent "    " (starlark-str x) ",\n")) xs))
               indent "]")))

;; ── labels and packages ─────────────────────────────────────────────────────────────────────

(defn split-label
  "[package name] of a //<pkg>:<name> label (package \"\" for //:<name>)."
  [label]
  (let [i (str/last-index-of label ":")]
    [(subs label 2 i) (subs label (inc i))]))

(defn relative-label
  "label as written inside package pkg: :<name> when it is in pkg, else the label unchanged."
  [label pkg]
  (let [[p n] (split-label label)]
    (if (= p pkg) (str ":" n) label)))

(defn build-file-path
  "The BUILD file of package pkg, root-relative."
  [pkg]
  (if (= pkg "") "BUILD.bazel" (str pkg "/BUILD.bazel")))

(defn packages
  "targets grouped by package: a vector of [pkg [target …]], packages sorted, targets by label."
  [targets]
  (let [m (reduce (fn [m t] (let [[p _] (split-label (:label t))]
                              (assoc m p (conj (get m p []) t))))
                  {} targets)]
    (vec (map (fn [p] [p (vec (sort-by :label (get m p)))]) (sort (keys m))))))

;; ── call-site shapes (SEAM: IMPL-PLAN §3.5, UNVERIFIED placeholder) ──────────────────────────

(def call-shape
  "The rules_vs call site per target :unit. PLACEHOLDER pending IMPL-PLAN §3.5: the load source,
   the rule symbol and the attribute set below are not derived from the plan (unreachable from this
   seat). Attributes are the build-gen target keys, 1:1."
  {:load "@rules_vs//vs:defs.bzl"
   :rules {:ns "vs_library"}
   :default-rule "vs_library"})

(defn rule-for [unit] (or (get (:rules call-shape) unit) (:default-rule call-shape)))

(defn kw-name [k] (if (keyword? k) (name k) (str k)))

(defn src-in-package
  "A root-relative source path as written in package pkg: relative to the package directory when
   it lies under it, else unchanged."
  [path pkg]
  (cond
    (= pkg "") path
    (str/starts-with? path (str pkg "/")) (subs path (inc (count pkg)))
    :else path))

(defn render-call
  "The rule call for target t inside package pkg."
  [t pkg]
  (let [[_ n] (split-label (:label t))
        deps (vec (sort (map #(relative-label % pkg) (:deps t))))]
    (str (rule-for (:unit t)) "(\n"
         "    name = " (starlark-str n) ",\n"
         "    ns = " (starlark-str (str (:ns t))) ",\n"
         "    srcs = " (starlark-list (vec (sort (map #(src-in-package % pkg) (:srcs t)))) "    ") ",\n"
         "    deps = " (starlark-list deps "    ") ",\n"
         "    sisters = " (starlark-list (vec (sort (map kw-name (:sisters t)))) "    ") ",\n"
         "    unit = " (starlark-str (kw-name (:unit t))) ",\n"
         ")\n")))

(defn rules-used [targets] (vec (sort (distinct (map #(rule-for (:unit %)) targets)))))

(def build-header
  "# Generated by toolchain/build-starlark.vs (vs.toolchain.build-starlark) from bazel.vs.edn; do not edit.\n")

(defn render-build-file
  "The BUILD.bazel text for package pkg holding targets."
  [pkg targets]
  (str build-header
       "load(" (starlark-str (:load call-shape))
       (apply str (map (fn [r] (str ", " (starlark-str r))) (rules-used targets)))
       ")\n"
       (apply str (map (fn [t] (str "\n" (render-call t pkg))) targets))))

;; ── the @deps bridge input (SEAM: IMPL-PLAN §3.5, UNVERIFIED placeholder format) ──────────────

(defn external-requires
  "A target's requires that no walked namespace resolves: its :requires minus the namespaces its
   :deps name. Sorted strings."
  [t]
  (let [dep-nses (set (map (fn [l] (second (split-label l))) (:deps t)))]
    (vec (sort (distinct (remove dep-nses (map str (:requires t))))))))

(def bridge-path "build/starlark/deps_bridge.bzl")

(defn bridge-text
  "The @deps bridge input: VS_EXTERNAL_REQUIRES, a dict of label -> its external requires (targets
   with none are omitted), labels sorted. Placeholder format pending IMPL-PLAN §3.5."
  [targets]
  (let [rows (keep (fn [t] (let [ext (external-requires t)] (when (seq ext) [(:label t) ext])))
                   (sort-by :label targets))]
    (str build-header
         "VS_EXTERNAL_REQUIRES = {"
         (if (empty? rows)
           "}\n"
           (str "\n"
                (apply str (map (fn [[l ext]] (str "    " (starlark-str l) ": " (starlark-list ext "    ") ",\n"))
                                rows))
                "}\n")))))

;; ── the tree ────────────────────────────────────────────────────────────────────────────────

(def manifest-path "build/starlark.manifest")

(defn render-manifest
  "One line per generated file, <sha256-hex> <path>, sorted by path."
  [files]
  (apply str (map (fn [[p text]] (str (sha/hex text) " " p "\n")) (sort-by first files))))

(defn generate-tree
  "The Starlark tree for targets: a vector of [path text], sorted by path, the manifest last-
   computed over every other file and included."
  [targets]
  (let [builds (map (fn [[pkg ts]] [(build-file-path pkg) (render-build-file pkg ts)]) (packages targets))
        files (vec (sort-by first (conj (vec builds) [bridge-path (bridge-text targets)])))]
    (vec (sort-by first (conj files [manifest-path (render-manifest files)])))))

(defn changed-paths
  "The paths whose text differs between trees a and b (vectors of [path text]), or that only one
   carries, sorted."
  [a b]
  (let [ma (into {} a) mb (into {} b)]
    (vec (sort (filter (fn [p] (not= (get ma p) (get mb p))) (distinct (concat (keys ma) (keys mb))))))))

;; ── the model (SEAM: W1-A build_model) ──────────────────────────────────────────────────────

(defn model-from-config
  "SEAM (W1-A): the build model from a bazel.vs.edn's data and the project's source files
   ({:path :text} …): W1-C's generate-targets over the files for the config's sisters, with the
   config's :targets overrides merged. Re-point at build_model when W1-A lands."
  [edn files]
  (let [sisters (vec (or (when (:sisters edn) (sort (keys (:sisters edn)))) [:vs]))]
    {:sisters sisters
     :targets (gen/merge-overrides (gen/generate-targets files sisters) (vec (:targets edn)))}))

(defn read-fixture-edn
  "SEAM (W1-A): the fixture reader — a bazel.vs.edn text read as data (nil text -> {})."
  [text]
  (if text (read-string text) {}))

(defn- read-or-nil [path] (try (slurp path) (catch Exception _ nil)))

(defn project-tree
  "The Starlark tree for the project at root (W1-C's project walk + overrides)."
  [root]
  (generate-tree (:targets (gen/generate-project root))))

(defn write-tree!
  "Write tree under root, creating directories; returns the file count."
  [root tree]
  (doseq [[p text] tree]
    (let [full (str root "/" p)
          i (str/last-index-of full "/")]
      (when i (session/mkdirs! (subs full 0 i)))
      (spit full text)))
  (count tree))

(defn stale-paths
  "The generated paths whose checked-in text under root differs from a fresh generation (or is
   missing), plus manifest-listed paths a fresh generation no longer emits. Empty = fresh."
  [root]
  (let [tree (project-tree root)
        fresh (into {} tree)
        old-manifest (or (read-or-nil (str root "/" manifest-path)) "")
        old-paths (keep (fn [line] (let [i (str/index-of line " ")] (when i (subs line (inc i)))))
                        (session/text-lines old-manifest))
        differing (filter (fn [[p text]] (not= (read-or-nil (str root "/" p)) text)) tree)]
    (vec (sort (distinct (concat (map first differing) (remove #(contains? fresh %) old-paths)))))))

(defn fresh?
  "True when root's checked-in Starlark tree is byte-identical to a fresh generation."
  [root]
  (empty? (stale-paths root)))
