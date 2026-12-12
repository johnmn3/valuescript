(ns vs.tool.build-census
  "build-census <root> <out-file> — THE BUILD-STEP CENSUS (Bazel build-out, Wave 0 lane A): walk the tree at
   <root> and write every build step it finds as EDN rows, one a line, in a {:repo :valuescript :steps [...]}
   fragment at <out-file>; print the row count. A row is {:step <kw> :file <path> :kind :script | :vs-tool |
   :doc-procedure | :host-build :does <one line> :inputs [...] :outputs [...] :tool <what runs it>}.

   The enumeration is the tree's own: the walk lists toolchain/, scripts/, src/vs/toolchain/, src/hosts/,
   src/hosts/cohost-boot/, src/term/hosts/c/, toolchain/wasm-threads/ and src/engine/ through vs.toolchain.session's
   list-dir (the WASI arms directly — (java.io.File. p) compiled in a tool's closure is an unreachable,
   measured and noted in vs.toolchain.session itself, so File is never touched here);
   each candidate file is read and classified by its name and its own head — a .vs file's ns docstring, a
   script's first comment line, its shebang's interpreter. package.json's scripts and bb.edn's tasks are read
   as data; the landing steps are read out of docs/procedure.md §3's table. :inputs/:outputs are declared
   only where a step's own documentation states its contract (the facts table below, from toolchain/README.md
   and docs/procedure.md); every other row carries [] — the census enumerates, Wave 1's model declares.

   Data and source files are not steps and are not emitted: *.md, *.tsv, *.txt, *.json (but for
   package.json's scripts), *.edn (but for bb.edn's tasks), *.wasm, *.facts, *.wat, *.c and directories.
   The caller's sweep reconciles what this walk skips (build/census.edn's :out-of-scope names them)."
  (:require [clojure.string :as str]
            [vs.toolchain.session :as session]))

;; ── small text helpers ─────────────────────────────────────────────────────────────────────────────────────

(defn- utf8-cut
  "n, moved back to the start of the UTF-8 sequence it falls inside: n is a byte offset (byte-count, byte-subs), and a cut
   inside a multibyte char wrote invalid UTF-8 into the census — MEASURED 2026-12-04, build_jit.vs's row cut at
   \"KEY (\" + 0xc2 (the first byte of §) once its path grew by src/."
  [s n]
  (loop [n n]
    (if (and (> n 0) (< n (vs.core/byte-count s)) (let [c (.charCodeAt s n)] (and (>= c 128) (< c 192))))
      (recur (dec n))
      n)))

(defn- first-line
  "The first line of s with runs of whitespace collapsed to one space, trimmed, capped at 240 bytes (never inside
   a UTF-8 sequence)."
  [s]
  (let [s (str/trim (str/replace (or s "") #"\s+" " "))]
    (if (> (vs.core/byte-count s) 240) (str (vs.core/byte-subs s 0 (utf8-cut s 237)) "...") s)))

(defn- lines-of [s] (str/split (or s "") #"\n"))

(defn- read-head
  "The file at path as text, or nil when it cannot be read."
  [path]
  (try (slurp path) (catch Exception _ nil)))

(defn- string-literal-at
  "[content next-index] for the string literal whose opening quote is at index i of s (a backslash escape
   reads as the escaped char; next-index is just past the closing quote), or nil when there is none."
  [s i]
  (when (and s (< i (vs.core/byte-count s)) (= (.charCodeAt s i) 34))
    (loop [j (inc i) acc ""]
      (if (>= j (vs.core/byte-count s))
        nil
        (let [c (.charCodeAt s j)]
          (cond
            (= c 92) (recur (+ j 2) (str acc (vs.core/byte-subs s (inc j) (min (vs.core/byte-count s) (+ j 2)))))
            (= c 34) [acc (inc j)]
            :else (recur (inc j) (str acc (vs.core/byte-subs s j (inc j))))))))))

(defn- string-literal
  "The content of the string literal whose opening quote is at index i of s, or nil."
  [s i]
  (first (string-literal-at s i)))

(defn- ws? [c] (or (= c 32) (= c 9) (= c 10) (= c 13)))

(defn- vs-docstring
  "A .vs file's ns docstring: the string literal after the ns name in the (ns …) form, or nil."
  [text]
  (let [i (vs.core/byte-index-of text "(ns ")]
    (when i
      (let [j (loop [j (+ i 4)]
                (if (or (>= j (vs.core/byte-count text)) (ws? (.charCodeAt text j))) j (recur (inc j))))
            k (loop [k j]
                (cond
                  (>= k (vs.core/byte-count text)) nil
                  (ws? (.charCodeAt text k)) (recur (inc k))
                  (= (.charCodeAt text k) 59) (let [e (vs.core/byte-index-of text "\n" k)]
                                                (when e (recur (inc e))))
                  :else k))]
        (when k (string-literal text k))))))

(defn- comment-does
  "A script's one-line description: a .py file's module docstring first line (line 1, or line 2 behind the
   shebang), else its first comment line — #-style or ;-style — with at least three letters (the shebang
   and bare rule lines skipped)."
  [text]
  (let [ls (lines-of text)
        doc (first (filter (fn [l] (str/starts-with? (str/trim l) "\"\"\"")) (take 3 ls)))]
    (or (when doc (first-line (subs (str/trim doc) 3)))
        (loop [ls ls]
          (when (seq ls)
            (let [l (str/trim (first ls))]
              (cond
                (str/starts-with? l "#!") (recur (rest ls))
                (or (str/starts-with? l "#") (str/starts-with? l ";"))
                (let [t (first-line (str/replace l #"^[#;]+ *" ""))]
                  (if (>= (count (re-seq #"[A-Za-z]" t)) 3) t (recur (rest ls))))
                (str/blank? l) (recur (rest ls))
                :else nil)))))))

(defn- shebang-tool
  "What runs a script, from its first line's interpreter; default bash."
  [text]
  (let [l (or (first (lines-of text)) "")]
    (cond
      (str/includes? l "python3") "python3"
      (str/includes? l "babashka") "babashka (bb)"
      (str/includes? l "/bb") "babashka (bb)"
      (str/includes? l "node") "node"
      (str/includes? l "awk") "awk"
      :else "bash")))

(defn- retired?
  "A step whose own head declares it retired."
  [text]
  (boolean (and text (str/includes? (vs.core/byte-subs text 0 (min (vs.core/byte-count text) 3000)) "RETIRED"))))

;; ── the facts table: declared inputs/outputs where the step's own docs state them ─────────────────────────

(def ^:private facts
  {"toolchain/byform-link"
   {:inputs  ["records/ (the linkstream of the records tree)" "the template, built in its work dir from the cut"
              "src/vs/kernel/wasm/kernel.wasm" "runtime.wasm"]
    :outputs ["<chain-work>/byform.wasm" "<chain-work>/byform.symtab" "<chain-work>/byform.names"
              "<chain-work>/byform.rec"]}
   "toolchain/byform-land"
   {:inputs  ["<chain-work>/byform.* (the link's artifact)" "<source-commit>"]
    :outputs ["<chain-work>/land/ (the nine landed files)" "the builder manifest"]}
   "toolchain/bake-cut"
   {:inputs  ["src/vs/kernel/wasm/vs1_node.wasm (the frozen pair) and its manifest"
              "the six kernel wasm-DSL ports (src/vs/kernel/wasm/*.vs)" "kernel.wasm" "runtime.wasm"
              "core_vars.vs + intern.vs (the core-name roster)"]
    :outputs ["<out>.wasm" "<out>.names" "<out>.symtab" "the cut's manifest.json"]}
   "toolchain/records.vs"
   {:inputs  ["the records tree" "a session's record stream (the write verb)"]
    :outputs ["the records tree's per-def layout" "linkstream / bundle / seal outputs, per verb"]}
   "toolchain/records.py"
   {:inputs  ["the records tree" "a session's record stream (the write verb)"]
    :outputs ["the records tree's per-def layout" "linkstream / bundle / seal outputs, per verb"]}
   "toolchain/session-start.vs"
   {:inputs  ["the records tree" "the vs/ sources" "the builder (src/vs/kernel/wasm/valuescript.wasm)"]
    :outputs ["a running session (serve / exec)" "the install bundle and builder image in the session cache"
              "harvested records (the harvest mode)"]}
   "toolchain/vs-build.vs"
   {:inputs  ["the worktree (sources + records/)"]
    :outputs ["per verb: --land the landed pair + the dev image; (no args) the harvest; mint a records tree"]}
   "toolchain/fixed-point"
   {:inputs  ["a records root" "a builder"]
    :outputs ["the fixed-point verdict (per-record producer digests)"]}
   "toolchain/check-fixtures"
   {:inputs  ["toolchain/fixtures/ (each .wasm and its expected .facts)"]
    :outputs ["a byte-for-byte verdict per fixture"]}
   "toolchain/check-linktools"
   {:inputs  ["toolchain/fixtures/linktools/ (the parity oracle)"]
    :outputs ["the CHECK-LINKTOOLS verdict line"]}
   "scripts/gate-battery"
   {:inputs  ["the vs/ tree"]
    :outputs ["one PASS / FAIL row per gate and a RESULT line (exit 0 green, 1 red)"]}
   "scripts/vs-wasm-leg"
   {:inputs  ["the command line" "a .vs program"]
    :outputs ["the vs CLI's verbs: the program compiled, linked and run"]}
   "scripts/kernel-rebuild"
   {:inputs  ["the kernel sources" "KERNEL_KEYSTREAM (set =1 explicitly at a kernel landing)"]
    :outputs ["kernel.wasm (the ks_lowered export present when the flag is set)"]}
   "scripts/kernel-module-build"
   {:inputs  ["the module sources" "KERNEL_KEYSTREAM"]
    :outputs ["runtime.wasm and the other kernel modules, per argument"]}
   "src/hosts/eve-mmap/build"
   {:inputs  ["src/hosts/eve-mmap/vs-eve-host.c" "the wasmtime 45.0.1 C API (fetched once into .work/)"]
    :outputs [".work/eve-mmap/vs-eve-host"]}
   "src/term/hosts/c/build"
   {:inputs  ["src/term/hosts/c/vs-embed.c" "the wasmtime 45.0.1 C API"]
    :outputs ["src/term/hosts/c/vs-embed (the C embedder)"]}})

;; ── the walk ───────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private areas
  "The walked areas: a directory, the :step prefix for its files (\"\" = the bare stem), the walk depth, and the
   subdirectories another area walks (:skip). The prefixes are the step names' and outlive the 2026-12-04 moves
   (hosts/ -> src/hosts/, cohost-boot/ -> src/hosts/cohost-boot/, wasm-threads/ -> toolchain/wasm-threads/,
   spike/chicory-selfhost/ -> src/engine/)."
  [{:dir "toolchain" :prefix "" :depth 1}
   {:dir "scripts" :prefix "scripts-" :depth 1}
   {:dir "src/vs/toolchain" :prefix "lib-" :depth 1}
   {:dir "src/hosts" :prefix "hosts-" :depth 2 :skip ["src/hosts/cohost-boot/"]}
   {:dir "src/hosts/cohost-boot" :prefix "cohost-boot-" :depth 1}
   {:dir "src/term/hosts/c" :prefix "term-c-" :depth 1}
   {:dir "toolchain/wasm-threads" :prefix "wasm-threads-" :depth 1}
   {:dir "src/engine" :prefix "spike-selfhost-" :depth 1}])

(defn- files-under
  "Every file under dir at most depth levels down, as root-relative paths, sorted. The stat and the listing
   go through vs.toolchain.session's WASI arms (dir?/exists?/list-dir): (java.io.File. p) in a tool's closure
   compiles to unreachable — measured, and the reason session carries these arms."
  [root dir depth]
  (when (session/dir? (str root "/" dir))
    (loop [entries (sort (session/list-dir (str root "/" dir))) d depth acc []]
      (if (empty? entries)
        acc
        (let [name (first entries)
              path (str dir "/" name)
              full (str root "/" path)]
          (cond
            (session/dir? full) (if (> d 1)
                                  (recur (rest entries) d (into acc (files-under root path (dec d))))
                                  (recur (rest entries) d acc))
            (session/exists? full) (recur (rest entries) d (conj acc path))
            :else (recur (rest entries) d acc)))))))

(defn- host-build-path?
  "A host's own build (src/hosts/<host>/…, hosts/ until 2026-12-04); cohost-boot moved in beside them and stays a script."
  [path]
  (and (str/starts-with? path "src/hosts/") (not (str/starts-with? path "src/hosts/cohost-boot/"))))

(defn- extension [name] (let [i (str/last-index-of name ".")] (when i (subs name (inc i)))))

(defn- stem [name] (let [i (str/last-index-of name ".")] (if i (subs name 0 i) name)))

(defn- row-for-file
  "The census row for one walked file, or nil when the file is data/source, not a step."
  [root path prefix]
  (let [name (subs path (inc (str/last-index-of path "/")))
        ext (extension name)
        step (keyword (str prefix (stem name)))]
    (cond
      (= ext "vs")
      ;; a spike probe or a wasm-threads bench program is not a build step
      (when-not (contains? #{"spike-selfhost-" "wasm-threads-"} prefix)
        (let [text (read-head (str root "/" path))
              doc (vs-docstring text)]
          {:step step :file path :kind :vs-tool
           :does (first-line (or doc (comment-does text) ""))
           :inputs (vec (get (get facts path) :inputs []))
           :outputs (vec (get (get facts path) :outputs []))
           :tool (if (= prefix "lib-")
                   "the shipped pair (a library the .vs tools require)"
                   "vs compile + wasmtime (the shipped pair)")}))
      (contains? #{"py" "awk" "sh"} ext)
      ;; under a host's own build (host-build-path?), only shell entry points are build steps; its .py files are host runtimes
      (when (or (not (host-build-path? path)) (= ext "sh"))
        (let [text (read-head (str root "/" path))]
          {:step step :file path :kind (if (host-build-path? path) :host-build :script)
           :does (first-line (or (comment-does text) ""))
           :inputs (vec (get (get facts path) :inputs []))
           :outputs (vec (get (get facts path) :outputs []))
           :tool (shebang-tool text)}))
      (nil? ext)
      (let [text (read-head (str root "/" path))]
        ;; under a host's own build only an entry point (#!) is a step: src/hosts/lpy/SOURCES is a fetch manifest
        (when (and text (str/starts-with? (or (first (lines-of text)) "")
                                          (if (host-build-path? path) "#!" "#")))
          {:step step :file path :kind (if (host-build-path? path) :host-build :script)
           :does (first-line (or (comment-does text) ""))
           :inputs (vec (get (get facts path) :inputs []))
           :outputs (vec (get (get facts path) :outputs []))
           :tool (shebang-tool text)}))
      :else nil)))

;; ── package.json, bb.edn, docs/procedure.md §3 ────────────────────────────────────────────────────────────

(defn- json-scripts
  "package.json's scripts as [name command] pairs, by a plain scan of its \"scripts\" block."
  [text]
  (let [i (vs.core/byte-index-of text "\"scripts\"")]
    (when i
      (let [open (vs.core/byte-index-of text "{" i)
            close (when open
                    (loop [j open d 0]
                      (cond
                        (>= j (vs.core/byte-count text)) nil
                        (= (.charCodeAt text j) 123) (recur (inc j) (inc d))
                        (= (.charCodeAt text j) 125) (if (= d 1) j (recur (inc j) (dec d)))
                        :else (recur (inc j) d))))]
        (when close
          (loop [j open acc []]
            (let [q (vs.core/byte-index-of text "\"" j)]
              (if (or (nil? q) (>= q close))
                acc
                (let [[name nend] (string-literal-at text q)
                      colon (when nend (vs.core/byte-index-of text ":" nend))
                      q2 (when colon (vs.core/byte-index-of text "\"" colon))
                      [cmd cend] (when q2 (string-literal-at text q2))]
                  (if (and name cmd)
                    (recur cend (conj acc [name cmd]))
                    acc))))))))))

(defn- package-rows [root]
  (let [text (read-head (str root "/package.json"))]
    (mapv (fn [[name cmd]]
            {:step (keyword (str "npm-" name)) :file "package.json" :kind :script
             :does (first-line (str "npm script `" name "`: " cmd))
             :inputs [] :outputs [] :tool "npm (node)"})
          (json-scripts text))))

(defn- bb-rows [root]
  (let [text (read-head (str root "/bb.edn"))]
    (when text
      (try
        (let [tasks (get (read-string text) :tasks)]
          (mapv (fn [k]
                  {:step (keyword (str "bb-" (name k))) :file "bb.edn" :kind :script
                   :does (first-line (or (get (get tasks k) :doc) ""))
                   :inputs [] :outputs [] :tool "babashka (bb)"})
                (sort-by name (remove #(= % :init) (keys tasks)))))
        (catch Exception _ [])))))

(def ^:private land-slugs
  [["harvest" "harvest"] ["kernel leg" "kernel-leg"] ["runtime leg" "runtime-leg"]
   ["linkstream" "linkstream"] ["THE LINK" "link"] ["the land" "land"]
   ["nine landed files" "install"] ["dev image" "dev-image"] ["vs test" "tests"]])

(defn- land-rows [root]
  (let [text (read-head (str root "/docs/procedure.md"))]
    (when text
      (let [i (str/index-of text "## 3.")
            j (when i (str/index-of text "\n## " (+ i 5)))
            section (when i (subs text i (or j (count text))))]
        (when section
          (->> (lines-of section)
               (filter (fn [l] (str/starts-with? l "| ")))
               (keep (fn [l]
                       (let [cell (first-line (second (str/split l #"\|")))]
                         (when (or (str/starts-with? (str/lower-case cell) "the ")
                                   (str/starts-with? cell "`vs test"))
                           (let [slug (second (first (filter (fn [[needle _]] (str/includes? cell needle))
                                                             land-slugs)))]
                             {:step (keyword (str "land-" (or slug "step")))
                              :file "docs/procedure.md" :kind :doc-procedure
                              :does cell :inputs [] :outputs []
                              :tool "bin/vs build --land (toolchain/vs-build.vs)"})))))
               (vec)))))))

;; ── the run ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- disambiguate
  "Step keywords are unique in the census (Wave 1 turns rows into targets): where two files share a base
   name (records.py beside records.vs, kernel-records beside kernel-records.vs), each colliding row whose
   file carries an extension gains it as a suffix; a file with no extension keeps the plain name."
  [rows]
  (let [counts (frequencies (map :step rows))]
    (mapv (fn [r]
            (if (> (get counts (:step r)) 1)
              (let [f (:file r)
                    i (str/last-index-of f ".")
                    ext (when (and i (not (str/includes? (subs f (inc i)) "/"))) (subs f (inc i)))]
                (if ext (assoc r :step (keyword (str (name (:step r)) "-" ext))) r))
              r))
          rows)))

(defn run
  "build-census <root> <out-file>: enumerate the build steps of the tree at <root> and write the EDN
   fragment to <out-file>; print the row count."
  [[root out-file]]
  (let [rows (vec (sort-by (fn [r] [(:file r) (name (:step r))])
                           (disambiguate
                            (concat (mapcat (fn [{:keys [dir prefix depth skip]}]
                                              (keep (fn [path] (row-for-file root path prefix))
                                                    (remove (fn [path] (some #(str/starts-with? path %) skip))
                                                            (files-under root dir depth))))
                                            areas)
                                    (package-rows root)
                                    (bb-rows root)
                                    (land-rows root)))))]
    (spit out-file
          (str "{:repo :valuescript\n :steps\n ["
               (str/join "\n  " (map pr-str rows))
               "]}\n"))
    (println (str "build-census: " (count rows) " steps -> " out-file))
    0))

(System/exit (run (vec *command-line-args*)))
