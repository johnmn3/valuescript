(ns vs.toolchain.cap-table
  "vs.toolchain.cap-table — the record LOADERS' copy of THE HOST-NAME TABLE (release-model PLAN §11.3, gate G9). It
   holds no name of its own: every row is derived from vs.toolchain.caps (type-system unit 4), the one table the record
   cap proof (vs.toolchain.release direct-caps) and the compile (analyzer.vs's CAPS-LABELS block) read too, so the three
   readers decide a name alike (test/vs/loader_caps_table_test.vs `the-loader-reads-the-proofs-table`). Its readers:
     - the record LOADERS, at load: src/engine/aot/vs-caps.h (vs-embed-native.c, so vs-boot.c), the C embedder
       src/term/hosts/c/vs-embed.c (which includes that header), and src/term/hosts/node/vs-caps.mjs (vs-load-node.mjs).
       Each loader carries the table as the block c-table-text / js-table-text render, byte for byte, between its
       BEGIN/END marks; test/vs/loader_caps_table_test.vs refuses a loader whose block differs from this namespace.
   THE LOADER RULE (G9): a record's leaf global l.<name> naming a host-bound name binds only when the instance grant holds
   every registry capability the name reaches. A name the table knows that reaches none binds under any grant (an mmap/
   name, whose one label is the constraint :vs/raw-memory, which no grant names; a pure export such as wasi/close). An
   unmapped name under a strict host prefix (System/ Thread/ wasi/ mmap/) is refused (unknown = refused, never passed),
   as direct-caps refuses it. The grant is the loader process's VS_GRANT (comma-separated registry names; set and empty:
   nothing granted); unset, it is loader-default-grant, the VS leg's runtime baseline (toolchain/vs-lib.vs vs-baseline) —
   so the refusal runs on every load, and a grant only narrows it.
   Before (unit 4's one-table commit, 2026-12-14): this namespace was a hand list (host-names, host-prefixes [System/
   wasi/], js-effects) beside unit 4's derived one. Thread/sleep (19 records) and every mmap/ name (mmap/i32: 254
   records) were under no prefix it held and bound unchecked; it mapped System/in, out and err, System/getProperty,
   wasi/fd-write, wasi/path-remove, wasi/ensure-dir, wasi/walk-entries, wasi/update-tree and wasi/pread, which the kernel
   does not export (no record spells one), and it did not check slurp, spit, sleep or vs.core/rt-write."
  (:require [clojure.string :as str]
            [vs.toolchain.caps :as caps]))

(defn- registry [ls] (set (filter string? ls)))

(def host-names
  "a host-bound name -> the registry capabilities it reaches: every name vs.toolchain.caps labels (host-vars and the
   vs.cap protocol methods) with at least one registry label, constraint labels dropped (no grant names one)"
  (into {} (keep (fn [[n ls]] (let [r (registry ls)] (when (seq r) [n r])))
                 (merge-with into caps/host-vars (caps/protocol-labels)))))

(def known-names
  "the names the table knows that reach no registry capability: every name of caps/host-vars whose labels are all
   constraint labels (the mmap/ names) and caps/pure-exports. Each binds under any grant"
  (into (sorted-set) (concat (keep (fn [[n ls]] (when (empty? (registry ls)) n)) caps/host-vars)
                             (keys caps/pure-exports))))

(def host-prefixes
  "the strict host prefixes: caps/host-prefixes outside caps/open-prefixes. A name under one that no table holds is
   UNKNOWN and refused, never passed"
  (vec (remove (fn [p] (contains? caps/open-prefixes p)) caps/host-prefixes)))

(def js-effects
  "js/ names by prefix: the kernel's by-name prefixes (caps/kernel-prefix-name-labels), then caps/js-effects in its order.
   The FIRST prefix that matches decides; every other js/ name is a runtime-served pure arm (caps/open-prefixes)"
  (vec (concat (map (fn [[p ls]] [p (registry ls)]) (sort-by first caps/kernel-prefix-name-labels))
               (map (fn [[p ls]] [p (registry ls)]) caps/js-effects))))

(defn js-caps
  "the caps a js/ name reaches (#{} for a pure arm)"
  [n]
  (or (some (fn [[p cs]] (when (str/starts-with? n p) cs)) js-effects) #{}))

(def loader-default-grant
  "the grant a loader holds when its process has no VS_GRANT: the VS leg's runtime baseline (the 12 names of
   toolchain/vs-lib.vs vs-baseline, the set build-proof proves every vs compile module to)"
  #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout"
    "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types"
    "wasi:io/poll" "wasi:io/streams" "wasi:random/random"})

(defn leaf-caps
  "the loader rule's reading of one leaf name: the set of caps it reaches (#{} for a name that reaches none), or
   :unknown for a name under a strict host prefix that no table holds"
  [n]
  (cond (contains? host-names n) (get host-names n)
        (contains? known-names n) #{}
        (str/starts-with? n "js/") (js-caps n)
        (some (fn [p] (str/starts-with? n p)) host-prefixes) :unknown
        :else #{}))

(defn leaf-refusal
  "the loader rule as data: nil when a leaf name binds under grant (a set of registry names), else
   {:name n :capability c} (the first ungranted cap, sorted) or {:name n :unknown true}"
  [n grant]
  (let [cs (leaf-caps n)]
    (if (= :unknown cs)
      {:name n :unknown true}
      (when-let [c (first (sort (remove (fn [c] (contains? grant c)) cs)))]
        {:name n :capability c}))))

;; ── the loaders' copies, rendered (the BEGIN/END block each loader carries) ─────────────────────────────────────────

(defn- host-rows [] (for [n (sort (keys host-names)) c (sort (get host-names n))] [n c]))
(defn- js-rows [] (for [[p cs] js-effects c (sort cs)] [p c]))
(def begin-mark "BEGIN vs.toolchain.cap-table")
(def end-mark "END vs.toolchain.cap-table")

(defn- c-pair [[a b]] (str "  {" (pr-str a) ", " (pr-str b) "},\n"))
(defn- c-strs [xs] (str/join "" (map (fn [x] (str "  " (pr-str x) ",\n")) xs)))

(defn c-table-text
  "the C block (src/engine/aot/vs-caps.h) between and including its marks"
  []
  (str "/* " begin-mark " (src/vs/toolchain/cap_table.vs c-table-text; test/vs/loader_caps_table_test.vs) */\n"
       "static const char *const VS_CAP_HOST[][2] = {\n" (str/join "" (map c-pair (host-rows))) "};\n"
       "static const char *const VS_CAP_KNOWN[] = {\n" (c-strs known-names) "};\n"
       "static const char *const VS_CAP_JS[][2] = {\n" (str/join "" (map c-pair (js-rows))) "};\n"
       "static const char *const VS_CAP_PREFIXES[] = {\n" (c-strs host-prefixes) "};\n"
       "static const char *const VS_CAP_DEFAULT_GRANT[] = {\n" (c-strs (sort loader-default-grant)) "};\n"
       "/* " end-mark " */\n"))

(defn- js-pair [[a b]] (str "  [" (pr-str a) ", " (pr-str b) "],\n"))

(defn js-table-text
  "the JS block (src/term/hosts/node/vs-caps.mjs) between and including its marks"
  []
  (str "// " begin-mark " (src/vs/toolchain/cap_table.vs js-table-text; test/vs/loader_caps_table_test.vs)\n"
       "export const HOST = [\n" (str/join "" (map js-pair (host-rows))) "];\n"
       "export const KNOWN = [\n" (c-strs known-names) "];\n"
       "export const JS = [\n" (str/join "" (map js-pair (js-rows))) "];\n"
       "export const PREFIXES = [\n" (c-strs host-prefixes) "];\n"
       "export const DEFAULT_GRANT = [\n" (c-strs (sort loader-default-grant)) "];\n"
       "// " end-mark "\n"))

(defn block-of
  "the text of a loader file from its BEGIN line through its END line (both whole lines), nil when it has none"
  [text]
  (let [b (str/index-of text begin-mark)
        e (str/index-of text end-mark)]
    (when (and b e)
      (let [s (inc (or (str/last-index-of (subs text 0 b) "\n") -1))
            t (str/index-of text "\n" e)]
        (subs text s (if t (inc t) (count text)))))))
