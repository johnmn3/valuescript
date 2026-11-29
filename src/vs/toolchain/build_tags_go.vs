(ns vs.toolchain.build-tags-go
  "vs.toolchain.build-tags-go — the Go Layer-1 capability tagger (Bazel build-out IMPL-PLAN §3.6; lane W4-C).

   Planning truth for the Go/glojure leg: read a target's Go sources, extract their import paths with the
   import site (file, line), and look each one up in the package-import table — DATA, not code:
   src/vs/toolchain/build_tags_go.edn, versioned with the rules. The answer is the target's inferred capability
   set in the §3.1 per-sister budget-map shape, {:caps {:glojure #{registry names}}}, plus FINDINGS:

   · a table row {:finding <kw> :reason …} (os/exec, syscall, plugin, C, unsafe) is a finding — a named,
     build-visible report that this surface is not a capability the graph grants. It is NEVER a tag: nothing
     derived from it enters the inferred set (fixture law, §3.6).
   · a package the table does not know, and that is not an in-graph Go dep handed in by :deps, is a TABLE GAP
     finding naming the package and the import site — never silently tagged with nothing.

   Every capability name the table carries is checked against the frozen registry vs.cap/capabilities at load
   (unknown name = ex-info :build-tags-go/unknown-capability); a finding row that also carries :caps is refused
   (:build-tags-go/finding-with-caps) — a finding can never smuggle a grant.

   Jank has NO Layer-1 tagger (§3.6: declared in bazel.vs.edn only): asking this namespace to tag the :jank leg
   throws :build-tags-go/no-tagger-for-leg, so no inferred set can exist for it.

   The import scanner is a line scanner over Go's import declarations (single `import \"p\"`, aliased, `_`/`.`
   forms, and parenthesized blocks; // and /* */ comments skipped); scanning stops at the first top-level
   func/type/var/const, since Go requires imports first. Solution code (rule 16): no host interop beyond
   reading the files it is handed."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cap :as cap]))

(def table-path "src/vs/toolchain/build_tags_go.edn")

(defn- fail [type msg data] (throw (ex-info (str "build-tags-go: " msg) (assoc data :type type))))

;; ── the table ───────────────────────────────────────────────────────────────────────────────────────

(defn- check-names [names where]
  (doseq [n names]
    (when-not (contains? cap/capabilities n)
      (fail :build-tags-go/unknown-capability
            (str "unknown capability " (pr-str n) " in " where " — the vs.cap registry is the single vocabulary")
            {:capability n :where where}))
    ;; wasi-capability-mapping-IMPL-PLAN §5.1: an export-direction interface (wasi:http/incoming-handler) is declared
    ;; by the world from a reachable handler impl; tags are imports, so a tag row naming one is a vocabulary error.
    (when (= :export (:direction (get cap/capabilities n)))
      (fail :build-tags-go/export-not-import
            (str (pr-str n) " in " where " is an export-direction interface — the world declares it from a reachable handler, it is never an import tag")
            {:capability n :where where}))))

(defn validate-table
  "The parsed table, checked: :leg a keyword, :runtime a set of registry names, every :packages row either
   {:caps #{registry names}} or {:finding kw :reason string} (never both). Returns the table."
  [t]
  (when-not (map? t) (fail :build-tags-go/bad-table "the table is not a map" {}))
  (when-not (= 1 (:table/version t)) (fail :build-tags-go/bad-table ":table/version is not 1" {}))
  (when-not (keyword? (:leg t)) (fail :build-tags-go/bad-table ":leg is not a keyword" {}))
  (when-not (set? (:runtime t)) (fail :build-tags-go/bad-table ":runtime is not a set" {}))
  (check-names (:runtime t) ":runtime")
  (doseq [[p row] (:packages t)]
    (when-not (and (string? p) (map? row)) (fail :build-tags-go/bad-table (str "bad row " (pr-str p)) {:package p}))
    (cond
      (contains? row :finding)
      (do (when (contains? row :caps)
            (fail :build-tags-go/finding-with-caps (str "finding row " p " carries :caps") {:package p}))
          (when-not (keyword? (:finding row))
            (fail :build-tags-go/bad-table (str "finding row " p " :finding is not a keyword") {:package p})))
      (set? (:caps row)) (check-names (:caps row) (str "package " p))
      :else (fail :build-tags-go/bad-table (str "row " p " is neither :caps nor :finding") {:package p})))
  t)

(defn read-table "table text -> the validated table" [text] (validate-table (read-string text)))

(defn load-table "the checked-in table, read relative to the working directory (the tree root)" []
  (read-table (slurp table-path)))

;; ── the import scanner ──────────────────────────────────────────────────────────────────────────────

(defn- quoted
  "the first Go string literal on line s (\"…\" or `…`), or nil"
  [s]
  (let [q (str/index-of s "\"")
        b (str/index-of s "`")
        [i c] (cond (and q b) (if (< q b) [q "\""] [b "`"]) q [q "\""] b [b "`"] :else [nil nil])]
    (when i
      (let [j (str/index-of s c (inc i))]
        (when j (subs s (inc i) j))))))

(defn- strip-line-comment [s]
  (let [i (str/index-of s "//")] (if (nil? i) s (subs s 0 i))))

(defn- top-decl? [s]
  (or (str/starts-with? s "func ") (str/starts-with? s "func(") (str/starts-with? s "type ")
      (str/starts-with? s "var ") (str/starts-with? s "const ")))

(defn go-imports
  "Go source text src (from file) -> [{:package p :file file :line n} …] in source order, n 1-based."
  [file src]
  (let [lines (str/split src #"\n")]
    ;; mode :top | :block (inside import ( … )); in-comment holds the mode to resume after a /* … */ run
    (loop [i 0 mode :top in-comment nil acc []]
      (if (>= i (count lines))
        acc
        (let [raw (nth lines i)
              n (inc i)
              hit (fn [s] (let [p (quoted s)] (if p (conj acc {:package p :file file :line n}) acc)))]
          (if in-comment
            (if (str/index-of raw "*/")
              (recur (inc i) in-comment nil acc)
              (recur (inc i) mode in-comment acc))
            (let [s (str/trim (strip-line-comment raw))]
              (cond
                (and (str/starts-with? s "/*") (nil? (str/index-of s "*/")))
                (recur (inc i) mode mode acc)

                (str/starts-with? s "/*")
                (recur (inc i) mode nil acc)

                (= mode :block)
                (if (str/starts-with? s ")")
                  (recur (inc i) :top nil acc)
                  (recur (inc i) :block nil (hit s)))

                (or (= s "import") (str/starts-with? s "import ") (str/starts-with? s "import(")
                    (str/starts-with? s "import\t"))
                (let [rest-s (str/trim (subs s 6))]
                  (if (str/starts-with? rest-s "(")
                    (let [inner (subs rest-s 1)]
                      (recur (inc i) (if (str/index-of inner ")") :top :block) nil (hit inner)))
                    (recur (inc i) :top nil (hit rest-s))))

                (top-decl? s) acc

                :else (recur (inc i) mode nil acc)))))))))

;; ── the tagger ──────────────────────────────────────────────────────────────────────────────────────

(defn- site [imp] {:file (:file imp) :line (:line imp)})

(defn tag-target
  "Infer one Go target's Layer-1 capability set.
     table    the validated package-import table (load-table / read-table)
     label    the target's label string
     sources  [{:file path :text go-source} …]
     opts     {:deps {import-path #{caps}}} — in-graph Go deps (the @go generated targets) with their own
              inferred sets; their caps join this target's, they are not table gaps
   -> {:label :leg <table :leg>
       :caps {<leg> #{…}}              the §3.1 per-sister budget map — runtime ∪ every capability row hit
       :imports [{:package :file :line :class :capability|:dep|:finding|:table-gap :caps #{…}} …]
       :findings [{:finding kw :package p :site {:file :line} :reason s} …]}
   A finding (table row or gap) contributes NOTHING to :caps."
  ([table label sources] (tag-target table label sources {}))
  ([table label sources opts]
   (let [leg (:leg table)
         deps (or (:deps opts) {})
         imps (vec (mapcat (fn [s] (go-imports (:file s) (:text s))) sources))
         rows (mapv (fn [imp]
                      (let [p (:package imp)
                            row (get (:packages table) p)]
                        (cond
                          (and row (contains? row :finding))
                          (assoc imp :class :finding :finding (:finding row) :reason (:reason row) :caps #{})
                          row (assoc imp :class :capability :caps (:caps row))
                          (contains? deps p) (assoc imp :class :dep :caps (get deps p))
                          :else (assoc imp :class :table-gap :finding :table-gap
                                       :reason (str "package " p " is absent from " table-path) :caps #{}))))
                    imps)
         findings (mapv (fn [r] {:finding (:finding r) :package (:package r) :site (site r) :reason (:reason r)})
                        (filterv (fn [r] (contains? #{:finding :table-gap} (:class r))) rows))
         caps (into (:runtime table) (mapcat (fn [r] (:caps r)) rows))]
     {:label label
      :leg leg
      :caps {leg caps}
      :imports (mapv (fn [r] (dissoc r :finding :reason)) rows)
      :findings findings})))

(defn tag-leg
  "Dispatch by leg: :glojure (and :go) tag through the table; :jank has no Layer-1 tagger (§3.6 — declared
   caps only), so asking for one throws :build-tags-go/no-tagger-for-leg. Any other leg is not this tagger's."
  [leg table label sources opts]
  (cond
    (contains? #{:glojure :go} leg) (tag-target table label sources opts)
    (= leg :jank) (fail :build-tags-go/no-tagger-for-leg
                        "jank has no Layer-1 tagger: its caps are declared in bazel.vs.edn and proven by build_proof"
                        {:leg leg :label label})
    :else (fail :build-tags-go/no-tagger-for-leg (str "no Go tagger for leg " leg) {:leg leg :label label})))
