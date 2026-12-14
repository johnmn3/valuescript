(ns vs.toolchain.cap-table
  "vs.toolchain.cap-table — the ONE table of host-bound names a record may name and the registry capabilities each
   reaches (release-model PLAN §11.3, gate G9). Two readers, one producer:
     - the record cap proof (vs.toolchain.release direct-caps), at delta cut, refreeze, hydrate and upgrade;
     - the record LOADERS, at load: src/engine/aot/vs-caps.h (vs-embed-native.c, so vs-boot.c), the C embedder
       src/term/hosts/c/vs-embed.c (which includes that header), and src/term/hosts/node/vs-caps.mjs (vs-load-node.mjs).
       Each loader carries the table as the block c-table-text / js-table-text render, byte for byte, between its
       BEGIN/END marks; test/vs/loader_caps_table_test.vs refuses a loader whose block differs from this namespace.
   THE LOADER RULE (G9): a record's leaf global l.<name> naming a host-bound name binds only when the instance grant holds
   every capability the name reaches; an unmapped name under a host prefix is refused (unknown = refused, never passed),
   as direct-caps refuses it. The grant is the loader process's VS_GRANT (comma-separated registry names; set and empty:
   nothing granted); unset, it is loader-default-grant, the VS leg's runtime baseline (toolchain/vs-lib.vs vs-baseline) —
   so the refusal runs on every load, and a grant only narrows it."
  (:require [clojure.string :as str]))

(def fs #{"wasi:filesystem/types" "wasi:filesystem/preopens"})

(def host-names
  "a host-bound Var name a record may name -> the registry capabilities it reaches. A name under a host prefix
   (System/ wasi/ js/) that is not a key here is UNKNOWN and refused, never passed."
  {"System/getenv" #{"wasi:cli/environment"}
   "System/getProperty" #{"wasi:cli/environment"}
   "System/currentTimeMillis" #{"wasi:clocks/wall-clock"}
   "System/nanoTime" #{"wasi:clocks/monotonic-clock"}
   "System/exit" #{"wasi:cli/exit"}
   ;; the standard streams (core.vs STREAMS: fd 0, 1, 2). The analyzer spells none of them as a leaf today (java-arm? roster:
   ;; currentTimeMillis exit getenv nanoTime); mapped so a record that did is proven, not refused as unknown
   "System/in" #{"wasi:cli/stdin"} "System/out" #{"wasi:cli/stdout"} "System/err" #{"wasi:cli/stderr"}
   "wasi/path-read" fs "wasi/path-write" fs "wasi/path-filestat" fs "wasi/path-readdir" fs
   "wasi/path-create-directory" fs "wasi/path-remove" fs "wasi/path-rename" fs "wasi/open" fs "wasi/close" fs
   "wasi/file-size" fs "wasi/fd-filetype" fs "wasi/fd-filestat" fs
   "wasi/fd-read" (conj fs "wasi:io/streams" "wasi:cli/stdin")
   "wasi/fd-write" (conj fs "wasi:io/streams" "wasi:cli/stdout" "wasi:cli/stderr")
   "wasi/path-unlink-file" fs "wasi/path-remove-directory" fs "wasi/pread" fs "wasi/ensure-dir" fs
   "wasi/walk-entries" fs "wasi/update-tree" fs})

(def host-prefixes ["System/" "wasi/"])

(def js-effects
  "js/ names (by prefix) that reach a capability. Every other js/ name is a runtime-served pure arm: the analyzer
   refuses a js/ name outside its JS-ARMS roster (src/vs/analyzer_scope.vs; scripts/check-js-roster, tier 1), so the
   record proof takes the roster's gate as given and maps only the effectful arms here (census 2026-12-06: the 127
   js/ names the records spell are Array/typed-array/Number/Math/Error arms, kr.* runtime rows and js/Date). The FIRST
   prefix that matches decides."
  [["js/Date" #{"wasi:clocks/wall-clock"}]
   ["js/performance" #{"wasi:clocks/monotonic-clock"}]
   ["js/setTimeout" #{"wasi:clocks/monotonic-clock"}] ["js/setInterval" #{"wasi:clocks/monotonic-clock"}]
   ["js/clearTimeout" #{"wasi:clocks/monotonic-clock"}] ["js/clearInterval" #{"wasi:clocks/monotonic-clock"}]
   ["js/queueMicrotask" #{"wasi:io/poll"}]
   ["js/process.exit" #{"wasi:cli/exit"}] ["js/process.env" #{"wasi:cli/environment"}]
   ["js/Math.random" #{"wasi:random/random"}] ["js/crypto" #{"wasi:random/random"}]
   ["js/console" #{"wasi:cli/stdout" "wasi:cli/stderr"}]
   ["js/fetch" #{"wasi:http/outgoing-handler" "wasi:http/types"}]])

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
   :unknown for a name under a host prefix that host-names does not map"
  [n]
  (cond (contains? host-names n) (get host-names n)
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
