(ns vs.toolchain.build-starlark
  "vs.toolchain.build-starlark — engine A's Starlark generator (Bazel build-out W3-B, PREP;
   IMPL-PLAN §3.5, §2.1; sibling of W1-C's vs.toolchain.build-gen and in its idiom). From a
   project's bazel.vs.edn (§3.1) and the targets build-gen generates over its :paths (overrides
   merged), emit the generated tree, repo-side under bazel/gen/ (§2.1, §3.5):

     bazel/gen/<pkg>/BUILD.bazel     one per package of the generated labels (<pkg> is the
                                     directory part of build-gen's //<pkg>:<ns> label), one rules_vs
                                     call site per target, targets sorted by name
     bazel/gen/deps.MODULE.bazel     the MODULE.bazel extension calls — the resolver bridges'
                                     inputs (§3.5: tools.deps → @deps, pip → @pip, go → @go) from
                                     bazel.vs.edn's :deps requests, pinned by bazel.lock.edn
     bazel/gen/gen.manifest          one line per generated file, <sha256> <path>, sorted — the
                                     Starlark half of check-build-gen-fresh (§4.3) reads it; its
                                     digest is the candidate bazel.lock.edn :generated-digest (§3.2)

   Every generated file is headed `# generated from bazel.vs.edn <digest> — do not edit` (§3.5 says
   `;;`, which is not a Starlark comment — see the W3-B design note). The header digest is the
   sha256 of the bazel.vs.edn text, so an edit to the EDN changes every file's first line; the
   bodies change only where the edit reaches (body-changed-paths measures that).

   Determinism: every collection is sorted before rendering; rendering is canonical (one attribute
   a line, multi-element lists one element a line with a trailing comma, buildifier's shape).

   The model is read through W1-A's vs.toolchain.build-model: read-config validates the §3.1
   schema, then validate runs again with the generated ∪ override labels so every override :deps
   edge must resolve (:build-model/unresolved-dep).
   SEAM (W3-C rules_vs): the .bzl load labels, the default rule symbol and the extension/tag names
   live only in call-shape and bridge-shape below; §3.5/§2.2 name the rules and the @deps/@pip/@go
   repos, not the load paths or tag names. No records for this namespace (W0-B ruling)."
  (:require [clojure.string :as str]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-gen :as gen]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.session :as session]
            [vs.toolchain.sha256 :as sha]))

;; ── Starlark literals ───────────────────────────────────────────────────────────────────────

(defn starlark-str
  "The Starlark string literal for s: double-quoted, with \\ \" and newline/tab/CR escaped."
  [s]
  (let [s (str s)
        n (vs.core/byte-count s)]
    (loop [i 0 start 0 acc []]
      (if (>= i n)
        (str "\"" (apply str (conj acc (vs.core/byte-subs s start n))) "\"")
        (let [c (.charCodeAt s i)
              esc (cond (= c 92) "\\\\" (= c 34) "\\\"" (= c 10) "\\n" (= c 9) "\\t" (= c 13) "\\r"
                        :else nil)]
          (if esc
            (recur (inc i) (inc i) (conj acc (vs.core/byte-subs s start i) esc))
            (recur (inc i) start acc)))))))

(defn starlark-list
  "The Starlark list literal for the strings xs at indent (spaces): [] when empty, one element
   inline, else one element a line with a trailing comma."
  [xs indent]
  (cond
    (empty? xs) "[]"
    (= 1 (count xs)) (str "[" (starlark-str (first xs)) "]")
    :else (str "[\n"
               (apply str (map (fn [x] (str indent "    " (starlark-str x) ",\n")) xs))
               indent "]")))

(defn kw-name [k] (if (keyword? k) (name k) (str k)))

(defn starlark-caps
  "The Starlark dict for a per-sister caps budget {<sister> #{<cap> …}}: sisters sorted, each
   value a sorted list of capability names."
  [caps indent]
  (if (empty? caps)
    "{}"
    (str "{\n"
         (apply str (map (fn [s] (str indent "    " (starlark-str (kw-name s)) ": "
                                      (starlark-list (vec (sort (map kw-name (get caps s)))) (str indent "    "))
                                      ",\n"))
                         (sort-by kw-name (keys caps))))
         indent "}")))

;; ── labels and packages ─────────────────────────────────────────────────────────────────────

(def gen-root "bazel/gen")

(defn split-label
  "[package name] of a //<pkg>:<name> label (package \"\" for //:<name>)."
  [label]
  (let [i (str/last-index-of label ":")]
    [(subs label 2 i) (subs label (inc i))]))

(defn gen-package
  "The generated package for a build-gen package: bazel/gen/<pkg> (bazel/gen for the root)."
  [pkg]
  (if (= pkg "") gen-root (str gen-root "/" pkg)))

(defn gen-label
  "A build-gen label as written in generated package gpkg: :<name> when its generated package is
   gpkg, else //bazel/gen/<pkg>:<name>."
  [label gpkg]
  (let [[p n] (split-label label)
        gp (gen-package p)]
    (if (= gp gpkg) (str ":" n) (str "//" gp ":" n))))

(defn build-file-path [gpkg] (str gpkg "/BUILD.bazel"))

(defn packages
  "targets grouped by generated package: a vector of [gpkg [target …]], sorted, targets by label."
  [targets]
  (let [m (reduce (fn [m t] (let [gp (gen-package (first (split-label (:label t))))]
                              (assoc m gp (conj (get m gp []) t))))
                  {} targets)]
    (vec (map (fn [p] [p (vec (sort-by :label (get m p)))]) (sort (keys m))))))

;; ── headers ─────────────────────────────────────────────────────────────────────────────────

(defn header
  "The first line of every generated file (§3.5, with Starlark's # comment)."
  [edn-digest]
  (str "# generated from bazel.vs.edn " (or edn-digest "none") " — do not edit\n"))

(defn strip-header
  "text without its first line."
  [text]
  (let [i (str/index-of text "\n")] (if i (subs text (inc i)) text)))

;; ── call sites (rules_vs's home: //bazel/rules_vs, John's ruling 2026-11-29) ────────────────

(def rules-vs-package
  "Where rules_vs lives: the directory bazel/rules_vs inside valuescript (John's ruling, relayed by the
   Coordinator 2026-11-29 12:14/12:20 PM ET). Generated files load it as a main-repo package, never as an
   @rules_vs repo."
  "//bazel/rules_vs")

(def call-shape
  "rules_vs call-site shape. The rule names come from IMPL-PLAN §2.2 (vs_library, …); the load label is
   rules_vs's vs/defs.bzl under rules-vs-package. A target's :rule (an override key, §3.1) names its rule;
   absent, the default."
  {:load (str rules-vs-package "/vs:defs.bzl")
   :default-rule "vs_library"})

(defn rule-for [t] (if (:rule t) (kw-name (:rule t)) (:default-rule call-shape)))

(defn src-label
  "A root-relative source path as a Bazel label: //:<path>. The project's sources sit in its root
   package — no BUILD file exists under its :paths (measured for VS at the W1-A merge: 0 outside
   bazel/gen/) — and a generated package under bazel/gen/ can only name a file outside itself by
   label. The root package must exist and export these files: that BUILD.bazel is the workspace
   skeleton's (W3-A), not this generator's."
  [path]
  (str "//:" path))

(defn render-call
  "The rule call for target t in generated package gpkg."
  [t gpkg]
  (let [[_ n] (split-label (:label t))]
    (str (rule-for t) "(\n"
         "    name = " (starlark-str n) ",\n"
         "    ns = " (starlark-str (str (:ns t))) ",\n"
         "    srcs = " (starlark-list (vec (sort (map src-label (:srcs t)))) "    ") ",\n"
         "    deps = " (starlark-list (vec (sort (map #(gen-label % gpkg) (:deps t)))) "    ") ",\n"
         "    sisters = " (starlark-list (vec (sort (map kw-name (:sisters t)))) "    ") ",\n"
         "    unit = " (starlark-str (kw-name (:unit t))) ",\n"
         (if (:caps t) (str "    caps = " (starlark-caps (:caps t) "    ") ",\n") "")
         ")\n")))

(defn render-build-file
  "The BUILD.bazel text for generated package gpkg holding targets."
  [gpkg targets edn-digest]
  (str (header edn-digest)
       "load(" (starlark-str (:load call-shape))
       (apply str (map (fn [r] (str ", " (starlark-str r))) (sort (distinct (map rule-for targets)))))
       ")\n"
       (apply str (map (fn [t] (str "\n" (render-call t gpkg))) targets))))

;; ── the resolver bridges' inputs (reconciled to W3-C rules_vs @ 6968085b) ─────────────────

(def bridge-shape
  "The resolver bridges rules_vs provides (W3-C prep, bazel-grok/compiled-hosts-rules-vs @ 6968085b, merged
   here read-only): tools.deps → @deps through rules_vs's vs/deps.bzl (under rules-vs-package) `deps` extension and its one `lock` tag
   (json + hub BUILD, rendered at LOCK time by rules_vs tools/deps_render.vs — resolution never runs at build
   time, §3.5). :maven requests are carried as a comment (they are resolved from deps.edn at lock time).
   §3.5 also names @pip and @go; rules_vs has no extension for them yet, so their requests are named in a
   comment, never dropped and never called against an extension that does not exist."
  {:maven {:bzl (str rules-vs-package "/vs:deps.bzl") :ext "deps" :repo "deps"
           :json "//build/deps:deps_lock.json" :build "//build/deps:deps.BUILD.bazel"}
   :unbuilt [:pip :go]})

(def module-path (str gen-root "/deps.MODULE.bazel"))

(defn- request-comment
  [what reqs]
  (str "# " what ":\n" (apply str (map (fn [r] (str "#   " (starlark-str r) "\n")) reqs))))

(defn render-module
  "The MODULE.bazel fragment for a bazel.vs.edn's :deps requests: the @deps bridge (rules_vs deps.lock) when
   there are :maven requests; requests of a §3.5 ecosystem rules_vs has no bridge for yet, and of an ecosystem
   §3.5 has no bridge for, each named in a comment — never dropped silently. Requests sorted."
  [deps edn-digest]
  (let [reqs (fn [eco] (vec (sort (map str (get deps eco)))))
        {:keys [bzl ext repo json build]} (:maven bridge-shape)
        mvn (reqs :maven)
        maven (when (seq mvn)
                (str "\n" (request-comment ":maven requests (pinned at lock time by rules_vs tools/deps_render.vs)" mvn)
                     ext " = use_extension(" (starlark-str bzl) ", " (starlark-str ext) ")\n"
                     ext ".lock(\n"
                     "    json = " (starlark-str json) ",\n"
                     "    build = " (starlark-str build) ",\n"
                     ")\n"
                     "use_repo(" ext ", " (starlark-str repo) ")\n"))
        unbuilt (keep (fn [eco] (let [r (reqs eco)]
                                  (when (seq r)
                                    (str "\n" (request-comment (str "no rules_vs bridge yet for :" (kw-name eco)
                                                                     " (IMPL-PLAN §3.5 names @" (kw-name eco) "); requests")
                                                                r)))))
                      (:unbuilt bridge-shape))
        known (set (cons :maven (:unbuilt bridge-shape)))
        unbridged (vec (sort (map kw-name (filter #(and (not (contains? known %)) (seq (get deps %))) (keys deps)))))]
    (str (header edn-digest)
         (or maven "")
         (apply str unbuilt)
         (if (seq unbridged)
           (str "\n# no resolver bridge in IMPL-PLAN §3.5 for: " (str/join ", " unbridged) "\n")
           ""))))

;; ── the tree ────────────────────────────────────────────────────────────────────────────────

(def manifest-path (str gen-root "/gen.manifest"))

(defn render-manifest
  [files edn-digest]
  (str (header edn-digest)
       (apply str (map (fn [[p text]] (str (sha/hex text) " " p "\n")) (sort-by first files)))))

(declare key-table-path key-table render-key-table)

(defn generate-tree
  "The generated tree for a model {:targets :deps :src-digests :edn-digest}: a vector of [path text]
   sorted by path — the BUILD files, the MODULE fragment, the key table — the manifest included."
  [{:keys [targets deps src-digests edn-digest]}]
  (let [builds (map (fn [[gp ts]] [(build-file-path gp) (render-build-file gp ts edn-digest)])
                    (packages targets))
        keys-file [key-table-path (render-key-table (key-table targets (fn [p] (get src-digests p))) edn-digest)]
        files (vec (sort-by first (conj (vec builds) [module-path (render-module (or deps {}) edn-digest)] keys-file)))]
    (vec (sort-by first (conj files [manifest-path (render-manifest files edn-digest)])))))

(defn changed-paths
  "Paths whose text differs between trees a and b, or that only one carries, sorted."
  [a b]
  (let [ma (into {} a) mb (into {} b)]
    (vec (sort (filter (fn [p] (not= (get ma p) (get mb p))) (distinct (concat (keys ma) (keys mb))))))))

(defn body-changed-paths
  "As changed-paths, comparing texts without their header line (manifest excluded: its body is
   the other files' digests)."
  [a b]
  (let [ma (into {} a) mb (into {} b)]
    (vec (sort (filter (fn [p] (and (not= p manifest-path)
                                    (not= (when (get ma p) (strip-header (get ma p))) (when (get mb p) (strip-header (get mb p))))))
                       (distinct (concat (keys ma) (keys mb))))))))

;; ── the model (W1-A: vs.toolchain.build-model) ─────────────────────────────────────────────

(defn read-edn
  "A bazel.vs.edn text read and schema-validated by build-model/read-config (nil -> {}: a
   project with no bazel.vs.edn generates from build-gen's defaults, unvalidated)."
  [text]
  (if text (model/read-config text) {}))

(defn- validated-targets
  "targets after build-model/validate of edn with the generated ∪ override labels, so an
   override's :deps edge to an unseen label is an error. edn {} (no file) is not validated."
  [edn targets]
  (when (seq edn) (model/validate edn {:labels (set (map :label targets))}))
  targets)

(defn model-from-config
  "The model from a bazel.vs.edn text and the project's source files ({:path :text} …): the
   text read through build-model, W1-C's generate-targets for its sisters, its :targets
   overrides merged, the result validated with the known labels."
  [edn-text files]
  (let [edn (read-edn edn-text)
        sisters (vec (or (when (:sisters edn) (sort (keys (:sisters edn)))) [:vs]))
        targets (gen/merge-overrides (gen/generate-targets files sisters) (vec (:targets edn)))]
    {:targets (validated-targets edn targets)
     :deps (:deps edn)
     :src-digests (into {} (map (fn [f] [(:path f) (cas/digest (:text f))]) files))
     :edn-digest (when edn-text (sha/hex edn-text))}))

(defn- read-or-nil [path] (try (slurp path) (catch Exception _ nil)))

(defn project-model
  "The model for the project at root: its bazel.vs.edn through build-model, W1-C's project
   walk + overrides, validated with the known labels."
  [root]
  (let [text (read-or-nil (str root "/bazel.vs.edn"))
        edn (read-edn text)
        g (gen/generate-project root)
        targets (validated-targets edn (:targets g))]
    {:targets targets
     :deps (:deps edn)
     :src-digests (into {} (map (fn [p] [p (cas/digest (or (read-or-nil (str root "/" p)) ""))])
                                (distinct (mapcat :srcs targets))))
     :edn-digest (:bazel-digest g)}))

(defn project-tree [root] (generate-tree (project-model root)))

(defn write-tree!
  "Write tree under root, creating directories; the file count."
  [root tree]
  (doseq [[p text] tree]
    (let [full (str root "/" p)
          i (str/last-index-of full "/")]
      (when i (session/mkdirs! (subs full 0 i)))
      (spit full text)))
  (count tree))

(defn- walk-files
  "The files at or under root-relative rel, as root-relative paths."
  [root rel]
  (let [full (str root "/" rel)]
    (if (session/dir? full)
      (mapcat (fn [n] (walk-files root (str rel "/" n))) (sort (session/list-dir full)))
      (if (session/exists? full) [rel] []))))

(defn files-on-disk
  "Every file under root's bazel/gen/, as root-relative paths, sorted ([] when there is no tree)."
  [root]
  (vec (sort (walk-files root gen-root))))

(defn sync-tree!
  "Regenerate: write tree under root (write-tree!) and remove every other file under bazel/gen/ — the
   generated tree is the generator's alone, so a hand-added file there goes with regeneration. The file
   count written."
  [root tree]
  (let [n (write-tree! root tree)
        keep (set (map first tree))]
    (doseq [p (files-on-disk root)]
      (when-not (contains? keep p) (wasi/path-unlink-file (str root "/" p))))
    n))

(defn stale-paths
  "Generated paths whose checked-in text under root differs from a fresh generation (a hand-edit)
   or is missing (a deletion), plus manifest-listed paths a fresh generation no longer emits, plus
   any other file under bazel/gen/ a fresh generation does not emit (an extra, hand-added file —
   the generated tree is the generator's alone, §4.3). Empty = fresh."
  [root]
  (let [tree (project-tree root)
        fresh (into {} tree)
        extra (remove #(contains? fresh %) (files-on-disk root))
        old (read-or-nil (str root "/" manifest-path))
        old-paths (if old
                    (keep (fn [line] (let [i (str/index-of line " ")]
                                       (when (and i (not (str/starts-with? line "#"))) (subs line (inc i)))))
                          (session/text-lines old))
                    [])
        differing (filter (fn [[p text]] (not= (read-or-nil (str root "/" p)) text)) tree)]
    (vec (sort (distinct (concat (map first differing) (remove #(contains? fresh %) old-paths) extra))))))

(defn fresh? [root] (empty? (stale-paths root)))

;; ── tree stamp (D3) ─────────────────────────────────────────────────────────────────────────

(defn tree-stamp
  "The Starlark tree's stamp (§3.2's bazel.lock.edn :generated-digest, D3): sha256 of the tree's
   gen.manifest text, which lists every other generated file's sha256. nil for a tree with no manifest."
  [tree]
  (when-let [m (get (into {} tree) manifest-path)] (sha/hex m)))

;; ── the key table (§3.3 "a checked-in key table the generator emits"; the generator's column) ──

(def key-table-path (str gen-root "/keys.edn"))

(def vs-leg-action
  "The VS leg's action fields as Wave 2's engine B keys them on integration (vs.toolchain.repl-build, W2-C,
   integration 9f2bdd2a: project-graph's eng/set-action; the action-key map is vs.build-engine key-inputs).
   Data here, not re-derived: engine B owns the action shape; the generator predicts its keys. :cmd is
   [\"vs-leg\" <the target's first source path>]."
  {:rule :vs.build/vs-leg-1
   :tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"}
   :env {}
   :grant nil
   :sister :vs
   :unit :ns})

(defn vs-targets
  "The targets with a VS leg (:vs among their sisters) — the units engine B builds (repl-build vs-targets)."
  [targets]
  (filterv (fn [t] (some (fn [x] (= x :vs)) (:sisters t))) targets))

(defn unit-digests
  "{label → §3.3 unit digest} of every VS-leg target: W1-B's unit-digest over {:unit :ns :sister :vs :records []
   (W0-B: none) :srcs [<its source's bytes digest>]} — engine B's (repl-build unit-digest). src-digest maps a
   root-relative source path to vs.toolchain.build-cas/digest of its text."
  [targets src-digest]
  (into {} (map (fn [t] [(:label t)
                         (bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [(src-digest (first (:srcs t)))]})])
                (vs-targets targets))))

(defn key-table
  "{label → §3.3 action key} of every VS-leg target: W1-B's action-key over vs-leg-action, :cmd naming its source,
   :inputs its own unit digest and its direct deps' that are VS-leg targets (engine B's graph: deps by the targets'
   :deps labels among its units)."
  [targets src-digest]
  (let [vts (vs-targets targets)
        units (unit-digests vts src-digest)]
    (into {} (map (fn [t]
                    [(:label t)
                     (bk/action-key {:rule (:rule vs-leg-action)
                                     :tool (:tool vs-leg-action)
                                     :cmd ["vs-leg" (first (:srcs t))]
                                     :env (:env vs-leg-action)
                                     :inputs (vec (cons (get units (:label t)) (keep #(get units %) (:deps t))))
                                     :sister (:sister vs-leg-action)
                                     :unit (:unit vs-leg-action)
                                     :grant (:grant vs-leg-action)})])
                  vts))))

(defn render-key-table
  "The key table's text: ;; header lines, then {:source :generator :keys {label key …}} — the format the
   key-equality harness reads — one entry a line, labels sorted."
  [table edn-digest]
  (let [ls (sort (keys table))]
    (str ";; generated from bazel.vs.edn " (or edn-digest "none") " — do not edit\n"
         ";; key table (IMPL-PLAN §3.3): each VS-leg target's action key, engine B's action shape (vs.toolchain.repl-build)\n"
         "{:source :generator\n :keys {"
         (str/join "\n        " (map (fn [l] (str (bk/canonical-edn l) " " (bk/canonical-edn (get table l)))) ls))
         "}}\n")))
