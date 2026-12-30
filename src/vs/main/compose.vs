;; compose.vs — what a program is composed of (ns vs.main.compose), BUILD-CUTOVER §5a group 2.
;;
;; scripts/vs-wasm-leg decides, before any compile, which sources are compiled in front of a program: the libraries
;; its requires name (lib_chain, over the library roots lib_roots and lib_path), each read in its dialect
;; (file_dialect, read_dialect). These are those functions in ValueScript, each answering what the bash function it
;; replaces answers — test/vs/main/ab.vs compares them, file by file, over every file `vs test --list` discovers.
;;
;; THE CONTEXT. The bash reads globals and the environment; these functions read a context map instead, so they are
;; pure over the files they read:
;;   :vsroot   VSROOT, the vs tree's root ("" when the tree is the preopen's root, as under `vs test`)
;;   :pwd      the working directory (PWD) relative paths are read against
;;   :env      {name value} — the environment variables the front reads (VS_SOURCE_DIR, VS_CLJ_ROOTS, VS_CLJS_ROOTS,
;;             VS_LIB_ROOTS, VS_GIT_ROOTS, VS_HOST_ROOTS, VS_EVE_ROOT, VS_PROGRAM_COPY, VS_PROGRAM_SOURCE,
;;             VS_RUN_COPY, VS_EVE_STREAM_USE, LIB_CHAIN_SKIP); an empty value is unset, as bash's ${X:-} reads it
;;   :table    the artifact's symbol table's bytes (art_table's file: the sealed sidecar `<artifact>.symtab`), or nil
;;   :carried  the namespaces the table carries (vs.main.read/symtab-namespaces), computed by `with-table`
;;   :roots    lib_roots, computed once by `with-roots` (lib_path reads it when it is there)
;;   :memo     an atom of answers already read — ns_requires and file_dialect per file, lib_path per namespace and
;;             roots, the table's answer per namespace — as the bash's TMPDIR cache keeps ns_requires; every answer
;;             it keeps is a function of the files and of the environment the context was made with (with-env starts
;;             it afresh)
;; A user namespace (Clojure's model); paths and text are read by byte through the host methods.

(ns vs.main.compose
  "Program composition for the `vs` front — lib_roots, lib_path, file_dialect, read_dialect, ns_requires, lib_chain
   — in ValueScript (BUILD-CUTOVER §5a group 2)."
  (:require [clojure.string :as str]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]))

;; ── the context ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn context
  "A composition context over the vs tree at `vsroot`, read from the working directory `pwd` with the environment
   `env` ({name value})."
  [vsroot pwd env]
  {:vsroot vsroot :pwd pwd :env (or env {}) :memo (atom {})})

(defn env
  "The environment variable `k` of the context; nil when it is unset or empty (bash ${k:-})."
  [ctx k]
  (let [v (get (:env ctx) k)] (when (and v (not= v "")) v)))

(defn heavy-locked
  "argv run under the heavy-job lock: flock <lock> argv… (flock(1) takes the lock, runs argv, and the lock goes when
   argv exits), or argv as it is when lock is nil or empty (no lock)"
  [argv lock]
  (if (and (some? lock) (not= lock "")) (into ["flock" lock] argv) argv))

(defn heavy-lock
  "VS_HEAVY_LOCK: the lock file a long release verb takes around each of its heavy processes, so it interleaves with
   other heavy jobs on a shared machine instead of holding them off for hours (2026-12-13: a cut of 156 deltas). Unset
   or empty: nil, no lock (the default; no machine's path is built in). A box sets it, e.g.
   VS_HEAVY_LOCK=/workspace/bigjob.lock. The front sees it only through vs.main/env-names."
  [ctx]
  (env ctx "VS_HEAVY_LOCK"))

(defn with-env
  "The context with the environment variable `k` set to `v` (nil unsets it); its memo and roots start afresh."
  [ctx k v]
  (-> ctx
      (assoc :env (if (nil? v) (dissoc (:env ctx) k) (assoc (:env ctx) k v)))
      (assoc :memo (atom {}))
      (dissoc :roots)))

(defn memo
  "The answer kept in the context's memo under `k`, computed by (f) the first time."
  [ctx k f]
  (if-let [m (:memo ctx)]
    (let [hit (get @m k :vs.main.compose/none)]
      (if (= hit :vs.main.compose/none)
        (let [v (f)] (swap! m assoc k v) v)
        hit))
    (f)))

(defn- path
  "The path `p` as the WASI arms read it: absolute against the context's working directory."
  [ctx p]
  (fs/absolute (:pwd ctx) p))

(defn file? [ctx p] (fs/file? (path ctx p)))
(defn directory? [ctx p] (fs/directory? (path ctx p)))

(defn read-source
  "The bytes of the file at `p`, or nil."
  [ctx p]
  (fs/read-text (path ctx p)))

(defn libs-dir
  "LIBS_DIR: the libs/ beside the vs tree (\"${VSROOT%/*}/libs\")."
  [ctx]
  (let [v (:vsroot ctx) i (fs/last-slash v)]
    (str (if (neg? i) v (.slice v 0 i)) "/libs")))

;; ── the artifact's symbol table (art_has_ns) ─────────────────────────────────────────────────────────────────────────

(defn- u32 [s k]
  (+ (.charCodeAt s k) (* 256 (.charCodeAt s (+ k 1))) (* 65536 (.charCodeAt s (+ k 2)))
     (* 16777216 (.charCodeAt s (+ k 3)))))

(defn symtab-namespaces
  "The namespaces a symbol table carries — the part before the first `/` of every row key, sorted, once each — or nil
   when `table` is no table: scripts/cljs-ns symtab-ns. A sealed sidecar is `VSYMSEAL` + 44 bytes + the image; the
   image is `VSYM`, its rows (24 bytes: key offset u32 into the pool, key length u16, …) at its offset @20 (their count
   @16), the pool at @32."
  [table]
  (let [o (if (str/starts-with? table "VSYMSEAL") 52 0)]
    (when (= "VSYM" (.slice table o (min (.-length table) (+ o 4))))
      (let [nrows (u32 table (+ o 16))
            roff (+ o (u32 table (+ o 20)))
            poff (+ o (u32 table (+ o 32)))]
        (vec (sort (loop [i 0 acc #{}]
                     (if (>= i nrows)
                       acc
                       (let [r (+ roff (* 24 i))
                             ko (u32 table r)
                             kl (+ (.charCodeAt table (+ r 4)) (* 256 (.charCodeAt table (+ r 5))))
                             key (.slice table (+ poff ko) (+ poff ko kl))
                             j (loop [j 0] (cond (>= j kl) -1 (= 47 (.charCodeAt key j)) j :else (recur (inc j))))]
                         (recur (inc i) (if (pos? j) (conj acc (.slice key 0 j)) acc)))))))))))

(defn with-table
  "The context with the artifact's symbol table `table` (its bytes, art_table's file) and the namespaces it carries."
  [ctx table]
  (assoc ctx :table table :carried (when table (set (symtab-namespaces table)))))

(defn art-has-ns?
  "art_has_ns: does the artifact carry the namespace `ns` — a row of its table is keyed `<ns>/<name>`."
  [ctx ns]
  (contains? (:carried ctx) ns))

(defn core-serves-ns?
  "Does the artifact's table hold `prog--<ns with . as ->--`: the core's members of a Clojure library (clojure.set's
   vs.core/prog--clojure-set--union …), which link by name for a Clojure-dialect requirer (lib_chain's grep)."
  [ctx ns]
  (memo ctx [:core-serves ns]
        (fn [] (let [t (:table ctx)]
                 (boolean (and t (not (neg? (.indexOf t (str "prog--" (str/replace ns "." "-") "--"))))))))))

(defn eve-stream-has-ns?
  "eve_stream_has_ns: is the compile in hand served by THE SERVED STREAM (VS_EVE_STREAM_USE names its directory) and
   does the stream carry `ns` (a line of its `namespaces`)."
  [ctx ns]
  (if-let [d (env ctx "VS_EVE_STREAM_USE")]
    (boolean (some (fn [l] (= l ns)) (rd/source-lines (or (read-source ctx (str d "/namespaces")) ""))))
    false))

(defn eve-stream-has-file?
  "eve_stream_has_file: is the compile in hand served by THE SERVED STREAM and was the stream compiled from the
   absolute file `f` under the vs tree — its `files.sha256` holds the line of `f`'s path under the tree."
  [ctx f]
  (let [d (env ctx "VS_EVE_STREAM_USE") v (str (:vsroot ctx) "/")]
    (boolean (and d (str/starts-with? f v)
                  (str/includes? (or (read-source ctx (str d "/files.sha256")) "")
                                 (str "  " (.slice f (.-length v) (.-length f))))))))

(defn prelude-of
  "prelude_of: the prelude file a composed compile argv names — the word after its last `test`, found in the first of
   its preopened directories after the first (each `--dir <d>::/<guest>` read as <d>) that holds it; nil when none."
  [ctx argv]
  (let [[name dirs] (reduce (fn [[name dirs prev] a]
                              [(if (= prev "test") a name)
                               (if (= prev "--dir")
                                 (conj dirs (let [i (loop [i (- (.-length a) 3)]
                                                      (cond (neg? i) -1 (= "::/" (.slice a i (+ i 3))) i :else (recur (dec i))))]
                                              (if (neg? i) a (.slice a 0 i))))
                                 dirs)
                               a])
                            [nil [] nil] argv)]
    (when (and name (not= name ""))
      (some (fn [d] (let [p (str d "/" name)] (when (file? ctx p) p))) (rest dirs)))))

;; ── dialects ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- under-root?
  "Does the file `f` (absolute) lie under one of the directories the colon-separated variable `k` lists (each read
   as `cd d && pwd`; one that is no directory is skipped)."
  [ctx f k]
  (boolean (some (fn [d] (when-let [a (fs/cd-pwd (:pwd ctx) d)] (fs/under? f a)))
                 (fs/colon-fields (env ctx k)))))

(defn- program-source
  "The file `f` (absolute) read where it came from: VS_PROGRAM_SOURCE when `f` is the scratch copy VS_PROGRAM_COPY."
  [ctx f]
  (if (and (env ctx "VS_PROGRAM_COPY") (= f (env ctx "VS_PROGRAM_COPY")))
    (or (env ctx "VS_PROGRAM_SOURCE") f)
    f))

(defn file-dialect
  "file_dialect: \"cljs\" for a .cljs file, \"clj\" for a .cljc file (the ruling of 2026-10-11), else \"clj\" under
   a VS_CLJ_ROOTS directory, \"cljs\" under a VS_CLJS_ROOTS one, \"clj\" otherwise — the file read where it came
   from (VS_PROGRAM_COPY → VS_PROGRAM_SOURCE)."
  [ctx file]
  (cond
    (str/ends-with? file ".cljs") "cljs"
    (str/ends-with? file ".cljc") "clj"
    :else (memo ctx [:file-dialect file]
                (fn [] (let [f (program-source ctx (fs/abs-file (:pwd ctx) file))]
                         (cond (under-root? ctx f "VS_CLJ_ROOTS") "clj"
                               (under-root? ctx f "VS_CLJS_ROOTS") "cljs"
                               :else "clj"))))))

(declare cohost-vs-roots)
(defn read-dialect
  "read_dialect: THE READ's dialect — \"vs\" for a file under a VS_HOST_ROOTS directory (a portable source written for
   many hosts: its :vs branches and :default), else file_dialect's answer."
  [ctx file]
  (let [f (fs/abs-file (:pwd ctx) file)]
    (if (or (and (env ctx "VS_HOST_ROOTS")
                 (some (fn [r] (when (directory? ctx r) (fs/under? f (fs/cd-pwd (:pwd ctx) r))))
                       (fs/colon-fields (env ctx "VS_HOST_ROOTS"))))
            ;; cohost's vendored roots are host roots always (toolchain/vs-build.vs mint-dialect, the family's mint):
            ;; MEASURED before (2026-12-04, the cohost family's mint), cohost.io read as clj took its :clj arms
            (some (fn [r] (fs/under? f r)) (cohost-vs-roots ctx)))
      "vs"
      (file-dialect ctx file))))

;; THE REQUIRES KEPT: a file's ns_requires answer outlives the process in <cache>/vs/req/<the path, escaped>, reused
;; while the file's stat signature (dev:ino:size:mtime-ns, fs/stat-sig), its read dialect and the front that read it
;; (VS_FRONT's own signature: another front may read requires another way) are the same — vs.main.build's THE DIGEST
;; KEPT, for the requires. MEASURED before (2026-12-02 12:38 AM ET, 0e7d1e1c37, linux-x86_64, 4 cores, load 0.2): `vs`
;; with no arguments — the REPL, John 2026-12-01 11:21 PM ET "Starting the repl is still super slow" — took 2.50-2.69 s
;; to its prompt: 0.29 s the front's boot, 0.27-0.31 s the REPL's own host and engine, and the rest lib_chain's walk
;; of the 22 sources of src/repl/repl.vs and src/repl/host.vs for edit_compile's two keys — each source read whole and scanned
;; three times here (src/vs/repl/vocab.vs, 144,675 B: 459 ms under strace) on every start, nothing compiled.
;; Kept as vs.main.build keeps a digest — only for an absolute path and a cache home the environment names
;; (XDG_CACHE_HOME or HOME) — and only for a source of the vs tree itself, read by a front the launcher named
;; (VS_FRONT): a scratch copy (`vs -e`'s e.vs, a run's copy under TMPDIR) has a new path every run, and one kept file
;; a run would only grow the cache. Otherwise the answer is read, as before.
(defn- requires-kept-file [ctx a]
  (let [home (or (env ctx "XDG_CACHE_HOME") (when-let [h (env ctx "HOME")] (str h "/.cache")))
        v (:vsroot ctx)]
    (when (and home (str/starts-with? home "/") (env ctx "VS_FRONT")
               (str/starts-with? v "/") (str/starts-with? a (str v "/")))
      (str home "/vs/req/" (str/replace a #"/" "%")))))

(defn- front-sig
  "The stat signature of the running front (VS_FRONT), \"-\" when it cannot be read; once a context."
  [ctx]
  (memo ctx [:front-sig] (fn [] (or (fs/stat-sig (path ctx (env ctx "VS_FRONT"))) "-"))))

(defn- requires-kept
  "THE REQUIRES KEPT's answer [py names] in `text` — `head`, the count of py, then py and the names, a line each —
   or nil when `text` is not that (no file, another head, cut short)."
  [text head]
  (when text
    (let [ls (rd/source-lines text)]
      (when (and (>= (count ls) 2) (= head (nth ls 0)))
        (let [n (parse-long (nth ls 1))
              xs (vec (drop 2 ls))]
          (when (and n (<= 0 n) (<= n (count xs)))
            [(subvec xs 0 n) (subvec xs n)]))))))

(defn- requires-keep!
  "THE REQUIRES KEPT written: `ans` ([py names]) under `head` in the file `kf`, through a rename. Not kept when a name
   is empty or holds a line break (it would not be read back as written)."
  [kf head [py names]]
  (when (every? (fn [x] (and (string? x) (not= x "") (not (re-find #"[\n\r]" x)))) (concat py names))
    (let [tmp (str kf "." (fs/unique))]
      (when (and (fs/mkdirs (.slice kf 0 (.lastIndexOf kf "/")))
                 (fs/write-file tmp (str head "\n" (count py) "\n"
                                         (str/join (map (fn [x] (str x "\n")) (concat py names))))))
        (when-not (fs/rename tmp kf) (fs/unlink tmp))))))

;; ── requires ─────────────────────────────────────────────────────────────────────────────────────────────────────────

;; type-system unit 4, second wave (2026-12-18, NOT BUILT, NOT TESTED). The analyzer adds a namespace to the ns form of
;; a program that declares a ceiling or a grant on its name (vs.analyzer/caps-note-ns!: ^{:vs/caps …} adds vs.cap,
;; ^{:vs/grant …} adds vs.host.roots, whose start! the namespace's first form then calls). It adds them to the form it
;; compiles; this chain is read from the source text, which does not hold them, so a program that did not also name
;; them in its own :require linked with vs.host.roots/start! unresolved (docs/examples/caps/refused.vs requires only
;; vs.cap). Read from the line that opens the ns form, `(ns ^{… :vs/grant …} name`, outside strings and comments; a
;; declaration whose metadata starts on a later line is not seen here, and such a program names the namespaces itself.
(defn- caps-requires [code-lines]
  (let [l (first (filter (fn [l] (str/starts-with? l "(ns ^")) code-lines))]
    (if (nil? l)
      []
      (concat (when (str/includes? l ":vs/caps") ["vs.cap"])
              (when (str/includes? l ":vs/grant") ["vs.host.roots"])))))

(defn ns-requires
  "ns_requires: the namespaces the file requires, each once, in order — its ns form's :require and :use specs (read in
   its read_dialect; vs.main.read/requires), then the libraries its top-level require / use forms quote
   (vs.main.read/top-level-requires), then vs.wasm.cabi when its code holds a :require-wit clause. [] for a file that
   cannot be read. (The bash prints an empty first line when the ns form names nothing; `ns-requires-lines` keeps it.)"
  [ctx file]
  (memo ctx [:ns-requires file]
        (fn []
          (let [dl (read-dialect ctx file)
                a (path ctx file)
                kf (requires-kept-file ctx a)
                sig (when kf (fs/stat-sig a))
                head (when sig (str "vs-req-v1 " (front-sig ctx) " " sig " " dl))
                kept (when head (requires-kept (fs/read-text kf) head))]
            (or kept
                (let [src (or (read-source ctx file) "")
                      py (rd/requires src dl)
                      ans [py
                           (rd/distinct-strings
                            (concat py
                                    (rd/top-level-requires src)
                                    (when (some (fn [l] (str/includes? l "(:require-wit")) (rd/code-lines src))
                                      ["vs.wasm.cabi"])
                                    (caps-requires (rd/code-lines src))))]]
                  (when (and head (= sig (fs/stat-sig a)))   ; unchanged while it was read: keep it
                    (requires-keep! kf head ans))
                  ans))))))

(defn requires-of
  "requires_of: the namespaces the file requires (ns-requires)."
  [ctx file]
  (nth (ns-requires ctx file) 1))

(defn ns-requires-lines
  "ns_requires's output, line for line: its names, after an empty first line when the ns form names nothing (the
   bash prints scripts/cljs-ns's empty answer as a line)."
  [ctx file]
  (let [[py names] (ns-requires ctx file)]
    (if (empty? py) (into [""] names) names)))

;; ── the library roots and paths ──────────────────────────────────────────────────────────────────────────────────────

(defn- hosts-vs-strings
  "The strings of hosts.edn's :vs row: `sed -n '/^ *:vs /,/\\]/p' | grep -o '\"[^\"]*\"' | tr -d '\"'` — the lines from
   one that starts `:vs ` (after spaces) through the next that holds a `]`, every double-quoted run on them."
  [text]
  (let [start? (fn [l] (let [i (loop [i 0] (if (and (< i (.-length l)) (= 32 (.charCodeAt l i))) (recur (inc i)) i))]
                         (str/starts-with? (.slice l i (.-length l)) ":vs ")))
        lines (loop [ls (rd/source-lines text) in false out []]
                (if (empty? ls)
                  out
                  (let [l (first ls)]
                    (cond
                      in (recur (rest ls) (not (str/includes? l "]")) (conj out l))
                      (start? l) (recur (rest ls) true (conj out l))
                      :else (recur (rest ls) false out)))))]
    (vec (mapcat (fn [l] (map (fn [m] (.slice m 1 (dec (.-length m)))) (re-seq #"\"[^\"]*\"" l))) lines))))

(defn eve-vs-roots
  "eve_vs_roots: eve's src, eve.text's src (<vsroot>/vendor/eve-text/src: the rope vs.src-api holds a buffer in; eve's
   own pin carries none) and eve's hosts.edn :vs adapter roots, absolute, in order; [] without an eve tree (VS_EVE_ROOT,
   else <vsroot>/vendor/eve, holding hosts.edn)."
  [ctx]
  (let [eve (or (env ctx "VS_EVE_ROOT") (str (:vsroot ctx) "/vendor/eve"))
        hosts (str eve "/hosts.edn")
        text (str (:vsroot ctx) "/vendor/eve-text")]
    (if-not (file? ctx hosts)
      []
      (into (vec (concat (when (directory? ctx (str eve "/src")) [(str (fs/cd-pwd (:pwd ctx) eve) "/src")])
                         (when (directory? ctx (str text "/src")) [(str (fs/cd-pwd (:pwd ctx) text) "/src")])))
            (for [r (hosts-vs-strings (or (read-source ctx hosts) ""))
                  :when (and (not= r "") (directory? ctx (str eve "/" r)))]
              (fs/cd-pwd (:pwd ctx) (str eve "/" r)))))))

(defn cohost-vs-roots
  "cohost's roots, absolute, in order: the emitted core's src (<vsroot>/vendor/cohost-core/src: cohost.core as cohost's
   codemod rewrote stock core.clj on VS, cohost-boot's emit) and the vendored cohost's (<vsroot>/vendor/cohost/src, the
   VS host's closure) — cohost is VS's own source, as eve is (deps.edn :cohost/vendor; specs/cohost-in-vs/PLAN.md K2);
   [] without them."
  [ctx]
  ;; kept in the memo: read-dialect asks it of every library a compile reads (the key a vector, lib-roots* below)
  (memo ctx [:cohost-vs-roots (:vsroot ctx) (:pwd ctx)]
        (fn [] (vec (for [d [(str (:vsroot ctx) "/vendor/cohost-core/src") (str (:vsroot ctx) "/vendor/cohost/src")]
                          :when (directory? ctx d)]
                      (fs/cd-pwd (:pwd ctx) d))))))

(defn- root-dirs
  "The directories the colon-separated variable `k` lists, each as written but its one trailing slash, in order."
  [ctx k]
  (vec (for [d (fs/colon-fields (env ctx k)) :when (directory? ctx d)] (fs/strip-one-slash d))))

(defn- edn-map-get
  "the value form under the keyword token `k` in a [:coll \"{\" items] form read with keep, or nil"
  [m k]
  (when (and (vector? m) (= :coll (nth m 0)) (= "{" (nth m 1)))
    (loop [xs (nth m 2)]
      (cond (< (count xs) 2) nil
            (= k (first xs)) (second xs)
            :else (recur (drop 2 xs))))))

(defn project-paths
  "THE PROJECT'S :paths — the working directory's deps.edn :paths (Clojure's default [\"src\"] when the file names
   none), each an absolute directory that exists, in order; [] without a deps.edn, and at the vs tree itself (its
   own src is already a root). `vs run app.vs` in a project then finds the project's namespaces with no VS_LIB_ROOTS,
   as the REPL does (vs.repl.session/deps-paths). Only the literal strings of a :paths vector are read: an alias
   keyword in it names no directory."
  [ctx]
  (let [pwd (:pwd ctx)
        f (str (fs/strip-one-slash pwd) "/deps.edn")
        home (fs/cd-pwd pwd (if (= "" (:vsroot ctx)) "/" (:vsroot ctx)))]
    (if (or (not (file? ctx f)) (= (fs/cd-pwd pwd ".") home))
      []
      (let [top (first (rd/read-forms (rd/strip-noise (or (read-source ctx f) "") true) true))
            v (edn-map-get top ":paths")
            strs (cond (nil? v) ["src"]
                       (and (vector? v) (= :coll (nth v 0)) (= "[" (nth v 1)))
                       (vec (keep (fn [x] (when (and (vector? x) (= :str (nth x 0))) (nth x 1))) (nth v 2)))
                       :else [])]
        (vec (keep (fn [p] (when-let [d (fs/cd-pwd pwd p)] (fs/strip-one-slash d))) strs))))))

(declare lib-roots*)

(defn lib-roots
  "lib_roots: the roots a required namespace is found under, in order — the program's own directory (VS_SOURCE_DIR),
   the project's deps.edn :paths (project-paths), VS_CLJ_ROOTS, the git libraries' roots (VS_GIT_ROOTS), <vsroot>/src, each libs/<lib>/src beside the tree, each
   vendored library under <vsroot>/vendor/cljs/, VS_CLJS_ROOTS, VS_LIB_ROOTS, then eve's (eve-vs-roots), then cohost's
   (cohost-vs-roots)."
  [ctx]
  ;; the key's variables are a VECTOR. MEASURED before (2026-12-02 12:20 AM ET, 0e7d1e1c37, linux-x86_64): written
  ;; `(map …)`, a lazy seq, the key was never found again — `(get {[:k "a" (map inc [1 2])] 1} [:k "a" (map inc [1 2])]
  ;; :miss)` answers :miss on this runtime (1 with mapv; Clojure answers 1 for both) — so the roots were computed at
  ;; every lib_path: 38 times in one start of the REPL (strace: 38 reads of vendor/eve/hosts.edn, 76 stats of each
  ;; of its 22 adapter roots), ~0.9 s of that start's 2.5 s
  (memo ctx [:lib-roots (:vsroot ctx) (:pwd ctx)
             (mapv (fn [k] (env ctx k)) ["VS_SOURCE_DIR" "VS_CLJ_ROOTS" "VS_GIT_ROOTS" "VS_CLJS_ROOTS" "VS_LIB_ROOTS" "VS_EVE_ROOT"])]
        (fn [] (lib-roots* ctx))))

(defn- lib-roots*
  [ctx]
  (let [own (env ctx "VS_SOURCE_DIR")]
    (vec (concat (when (and own (directory? ctx own)) [(fs/strip-one-slash own)])
                 (project-paths ctx)
                 (root-dirs ctx "VS_CLJ_ROOTS")
                 (root-dirs ctx "VS_GIT_ROOTS")
                 [(str (:vsroot ctx) "/src")]
                 (fs/glob-dirs (:pwd ctx) (libs-dir ctx) "src")
                 (fs/glob-dirs (:pwd ctx) (str (:vsroot ctx) "/vendor/cljs") "")
                 (root-dirs ctx "VS_CLJS_ROOTS")
                 (root-dirs ctx "VS_LIB_ROOTS")
                 (eve-vs-roots ctx)
                 (cohost-vs-roots ctx)))))

(defn with-roots
  "The context with lib_roots computed once (lib-path reads it)."
  [ctx]
  (assoc ctx :roots (lib-roots ctx)))

(defn eve-internal-requirer?
  "eve_internal_requirer: may the file `file` require eve.* — it lies in VS's own trees (src, test
   under <vsroot>), in eve's (VS_EVE_ROOT, else the vendored tree) or in eve.text's (<vsroot>/vendor/eve-text). A scratch copy is read where it came from
   (VS_PROGRAM_COPY → VS_PROGRAM_SOURCE; `vs run`'s VS_RUN_COPY → VS_SOURCE_DIR)."
  [ctx file]
  (if (or (nil? file) (= file ""))
    false
    (let [eve (or (env ctx "VS_EVE_ROOT") (str (:vsroot ctx) "/vendor/eve"))
          f (program-source ctx (fs/abs-file (:pwd ctx) file))
          f (if (and (env ctx "VS_RUN_COPY") (env ctx "VS_SOURCE_DIR") (= f (env ctx "VS_RUN_COPY")))
              (str (env ctx "VS_SOURCE_DIR") "/" (fs/basename f))
              f)
          f (fs/absolute (:pwd ctx) f)
          v (:vsroot ctx)]
      (boolean (some (fn [d] (when (directory? ctx d) (fs/under? f (fs/cd-pwd (:pwd ctx) d))))
                     [(str v "/src") (str v "/test") eve (str v "/vendor/eve-text")])))))

(defn- eve-ns? [ns] (or (= ns "eve") (str/starts-with? ns "eve.")))

(defn ns-rel
  "A namespace's path under a root, without its extension: a.b-c → a/b_c."
  [ns]
  (-> ns (str/replace "." "/") (str/replace "-" "_")))

(defn lib-path
  "lib_path: the first file that defines the namespace `ns` over the roots (lib_roots) and the extensions — .vs, .clj,
   .cljc, .cljs; for a ClojureScript requirer (`dialect` \"cljs\") .vs, .cljs, .clj, .cljc — or nil. An eve.*
   namespace is found only for an internal requirer (eve-internal-requirer?), and under eve's own roots
   (eve-vs-roots) before the others: a project that carries its own copy of eve's sources on its :paths (atom.broker's
   src/eve, beside its deps.edn) would otherwise shadow the vendored tree, and the copy — outside eve's tree, so no
   internal requirer — could then require nothing of eve (MEASURED 2026-12-04, 8ad17c601: `build-cf-worker` of
   atom.broker's broker/main.vs from atom.broker's root, `Could not locate eve/net/json… (required by broker.cljc)`,
   the requirer atom.broker/src/eve/net/broker.cljc, byte-identical to the vendored one). A namespace eve's tree does
   not carry is still found on the other roots, in their order."
  ([ctx ns] (lib-path ctx ns nil nil))
  ([ctx ns dialect requirer]
   (when (or (not (eve-ns? ns)) (eve-internal-requirer? ctx requirer))
     (let [roots (or (:roots ctx) (lib-roots ctx))
           cljs (= dialect "cljs")]
       (memo ctx [:lib-path ns cljs roots]
             (fn []
               (let [rel (ns-rel ns)
                     exts (if cljs ["vs" "cljs" "clj" "cljc"] ["vs" "clj" "cljc" "cljs"])
                     roots (if (eve-ns? ns)
                             (let [e (memo ctx [:eve-roots (:vsroot ctx) (:pwd ctx) (env ctx "VS_EVE_ROOT")]
                                           (fn [] (eve-vs-roots ctx)))]
                               (into e (remove (set e) roots)))
                             roots)]
                 (some (fn [root]
                         (some (fn [ext] (let [p (str root "/" rel "." ext)] (when (file? ctx p) p))) exts))
                       roots))))))))

;; ── the chain ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- chain-step
  "lib_chain's walk of the file `f` over [seen out]: each namespace it requires whose source is found, is not carried
   by the artifact, the served stream or (for a Clojure-dialect file) the core's members, and is not seen yet, is
   walked, then appended."
  [ctx f acc]
  (let [dl (file-dialect ctx f)
        skip (set (str/split (or (env ctx "LIB_CHAIN_SKIP") "") #" "))]
    (reduce (fn [[seen out :as acc] ns]
              (if (contains? skip ns)
                acc
                (let [p (lib-path ctx ns dl f)]
                  (cond
                    (nil? p) acc
                    (art-has-ns? ctx ns) acc
                    (eve-stream-has-ns? ctx ns) acc
                    (and (= dl "clj") (core-serves-ns? ctx ns)) acc
                    (contains? seen p) acc
                    :else (let [[seen out] (chain-step ctx p [(conj seen p) out])]
                            [seen (conj out p)])))))
            acc (requires-of ctx f))))

(defn lib-chain
  "lib_chain: the sources the file's requires name, transitively, each after the libraries it requires, each once —
   the file itself excluded. A namespace with no source on the roots (clojure.test), one the artifact carries, one
   the served stream carries, one LIB_CHAIN_SKIP names, and, for a Clojure-dialect requirer, one the core's members
   serve, is not a library here."
  [ctx file]
  (nth (chain-step ctx file [#{} []]) 1))

(defn foreign-dir-pairs
  "foreign_dirs as [[host guest] …]: the requiring file's own directory (VS_SOURCE_DIR, else the working directory)
   at /vs1-src, the working directory at /vs1-cwd."
  [ctx]
  [[(or (env ctx "VS_SOURCE_DIR") (:pwd ctx)) "/vs1-src"] [(:pwd ctx) "/vs1-cwd"]])

(defn foreign-dirs
  "foreign_dirs: the two preopens a compile reads foreign modules through — the requiring file's own directory
   (VS_SOURCE_DIR, else the working directory) at /vs1-src, the working directory at /vs1-cwd — as wasmtime words."
  [ctx]
  ["--dir" (str (or (env ctx "VS_SOURCE_DIR") (:pwd ctx)) "::/vs1-src") "--dir" (str (:pwd ctx) "::/vs1-cwd")])

;; ── git coordinates, carried data, the JS aliases, the default modules ───────────────────────────────────────────────

(defn git-deps
  "git_deps: the file's git dependencies, [ns repo pin] each (vs.main.read/git-deps over its read_dialect)."
  [ctx file]
  (rd/git-deps (or (read-source ctx file) "") (read-dialect ctx file)))

(defn- top-level-forms
  "The top-level forms of `src`, in order, each as its lines' text up to a `;` outside a string (the awk appends every
   byte before that one, an escape's two included), every line with its newline (carried_data's awk: a form is the
   lines from one where the bracket depth is 0 to the next line ending at depth 0 outside a string). A blank or
   comment line is a form of its own, of blanks."
  [src]
  (loop [ls (rd/source-lines src) d 0 ins false buf [] out []]
    (if (empty? ls)
      out
      (let [line (first ls)
            n (.-length line)
            [k d ins] (loop [i 0 d d ins ins]
                        (if (>= i n)
                          [n d ins]
                          (let [c (.charCodeAt line i)]
                            (cond
                              ins (cond (= c 92) (recur (+ i 2) d ins)
                                        (= c 34) (recur (inc i) d false)
                                        :else (recur (inc i) d ins))
                              (= c 59) [i d ins]
                              (= c 92) (recur (+ i 2) d ins)
                              (= c 34) (recur (inc i) d true)
                              (or (= c 40) (= c 91) (= c 123)) (recur (inc i) (inc d) ins)
                              (or (= c 41) (= c 93) (= c 125)) (recur (inc i) (dec d) ins)
                              :else (recur (inc i) d ins)))))
            o (.slice line 0 (min k n))
            buf (conj buf o "\n")]
        (if (and (= d 0) (not ins))
          (recur (rest ls) d ins [] (conj out (str/join buf)))
          (recur (rest ls) d ins buf out))))))

(defn top-level-defs
  "The top-level `(def …)` forms of `src` — never defn / defmacro / declare — each as top-level-forms gives it, kept
   when it starts `(def` then a blank, a newline or `^` (carried_data's awk)."
  [src]
  (str/join (filter (fn [b] (re-find #"^[ \t\n]*\(def[ \t\n^]" b)) (top-level-forms src))))

(defn- defn-head
  "[name rest] of a top-level `(defn …)` or `(defn- …)` form `b`: its name (after a `^…` word, if any) and the text
   after it with an optional docstring and an optional attribute map skipped — or nil for any other form."
  [b]
  (when-let [m (re-find #"^[ \t\n]*\(defn-?[ \t\n]+(\^[^ \t\n]+[ \t\n]+)?([^ \t\n\[\]()\"]+)[ \t\n]*" b)]
    (let [r (.slice b (.-length (nth m 0)))
          r (if-let [ds (re-find #"^\"([^\"\\]|\\.)*\"[ \t\n]*" r)] (.slice r (.-length (nth ds 0))) r)
          n (.-length r)
          r (if (str/starts-with? r "{")
              (loop [i 0 d 0]
                (if (>= i n)
                  r
                  (let [c (.charCodeAt r i)]
                    (cond (= c 123) (recur (inc i) (inc d))
                          (and (= c 125) (= d 1)) (str/triml (.slice r (inc i)))
                          (= c 125) (recur (inc i) (dec d))
                          :else (recur (inc i) d)))))
              r)]
      [(nth m 2) r])))

(defn- multi-arity-name
  "The name of the form `b` when it is a top-level defn whose bodies are arities — a list after its name, docstring and
   attribute map — else nil."
  [b]
  (when-let [h (defn-head b)]
    (when (str/starts-with? (nth h 1) "(") (nth h 0))))

(defn- word-delim?
  "Does the character code `c` end a word of a form's text: a blank, a bracket, a quote, a backslash or one of
   `` ,;@^~ (multi-arity-carry's words, the backslash added: outside a string it starts a character literal)."
  [c]
  (or (= c 32) (= c 9) (= c 10) (= c 13) (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125)
      (= c 34) (= c 39) (= c 96) (= c 44) (= c 59) (= c 64) (= c 94) (= c 126) (= c 92)))

(defn- string-close
  "The index after the string of `b` whose text starts at `i`, just after its opening quote (a backslash takes the
   character after it, as top-level-forms reads it)."
  [b i n]
  (loop [j i]
    (cond (>= j n) n
          (= (.charCodeAt b j) 92) (recur (+ j 2))
          (= (.charCodeAt b j) 34) (inc j)
          :else (recur (inc j)))))

(defn qualify-siblings
  "`b` with each name of the set `names` spelled `<ns>/<name>` wherever `b` reads it as a reference: a whole word
   outside a string and a character literal, not quoted, syntax-quoted or var-quoted (the character before it is not
   ' or `). Every other character of `b` is kept."
  [ns names b]
  (let [n (.-length b)]
    (loop [i 0 from 0 out []]
      (if (>= i n)
        (str/join (conj out (.slice b from n)))
        (let [c (.charCodeAt b i)]
          (cond
            (= c 34) (recur (string-close b (inc i) n) from out)
            (= c 92) (recur (min n (+ i 2)) from out)
            (word-delim? c) (recur (inc i) from out)
            :else (let [j (loop [j (inc i)] (if (or (>= j n) (word-delim? (.charCodeAt b j))) j (recur (inc j))))
                        t (.slice b i j)
                        q (if (> i 0) (.charCodeAt b (dec i)) 32)]
                    (if (and (contains? names t) (not= q 39) (not= q 96))
                      (recur j j (conj out (.slice b from i) ns "/" t))
                      (recur j from out)))))))))

(defn multi-arity-carry
  "A carried namespace's multi-arity defns as the program compiles them: each multi-arity `(defn …)` form of `src`
   (the namespace `ns`) as top-level-forms gives it, with every other defn of `src` its body names spelled
   `<ns>/<name>` (qualify-siblings) — \"\" when it has none. A multi-arity member has no entry a program's call binds:
   the call binds the member's row by name and reaches its trap stub (macros.vs:758, \"a multi-arity member …
   host-calls at every call site\"; there is no host). So the program compiles its own copy, and the copy calls the
   namespace's single-arity and variadic members by name, as any call does. MEASURED before (2026-12-14, unit 7's probe
   pair P3 at 56870ce02, VS_SOURCEMAP=0): `(m/expand-if-not 'a 'b)` from a program requiring vs.macros → `RUN-TRIP
   form 17 vs.macros/expand-if-not`; the copy with `(declare -if-not2 -if-not3)` answers `[(if (not a) b) (if (not a) b
   c)]` for both arities, and the copy alone refuses `Unable to resolve symbol: -if-not2`. A variadic member answers
   without a copy (`(m/expand-thread-first 'x '(f a))` reached its body, same pair). A copy whose body names an alias
   (str/…) refuses at the program's compile, named: the carried ns form requires nothing.
   Unit 7 named the members with that `(declare …)`, which in a language namespace named them for analysis and made no
   var. Type-system unit N made `declare` Clojure's in every namespace (a var, unbound until its def) and deleted the
   language marker, so the copy spells the members qualified, as the corpus spells a name the link serves
   (`vs.analyzer/make-vector`); and every carried namespace gets its copies. MEASURED (2026-12-16, main 7a1a33a5e97):
   each of the 18 namespaces its builder carries that has a source carried the marker, so they are the namespaces that
   got copies before. Their 13 copies name 29 other members in their text (docstrings included); none of those names
   is quoted in a copy, and none is bound as a local where it is used (each occurrence inside a binding vector is a
   call in an init)."
  [ns src]
  (let [fs (top-level-forms src)
        multi (vec (filter (fn [b] (some? (multi-arity-name b))) fs))]
    (if (empty? multi)
      ""
      (let [own (set (keep (fn [b] (multi-arity-name b)) multi))
            others (set (remove (fn [nm] (contains? own nm)) (keep (fn [b] (when-let [h (defn-head b)] (nth h 0))) fs)))]
        (str/join (map (fn [b] (qualify-siblings ns others b)) multi))))))

(defn- carried-step
  "carried_chain's walk of the source `f` over [seen out]: each namespace it requires that the artifact carries and
   that has a source at <vsroot>/src/<ns>.vs, and is not seen yet, is walked, then appended as [ns path] — lib-chain's
   walk (chain-step) over the carried namespaces."
  [ctx f acc]
  (reduce (fn [[seen out :as acc] ns]
            (let [p (str (:vsroot ctx) "/src/" (ns-rel ns) ".vs")]
              (if (or (contains? seen ns) (not (file? ctx p)) (not (art-has-ns? ctx ns)))
                acc
                (let [[seen out] (carried-step ctx p [(conj seen ns) out])]
                  [seen (conj out [ns p])]))))
          acc (requires-of ctx f)))

(defn carried-chain
  "carried_chain: the carried namespaces the file composes the data of, [ns path] each — every namespace the file
   requires that the artifact carries and that has a source at <vsroot>/src/<ns>.vs, and transitively every such
   namespace their sources require, each after the ones it requires, each once. A carried member reads the value defs
   of its namespace AND of the carried namespaces it requires, so a program requiring one composes them all. MEASURED
   before (2026-12-14, unit 7's probe pair P3 at 56870ce02, VS_SOURCEMAP=0): a program requiring vs.toolchain.meter
   alone, which requires vs.meter.schedule, read none of schedule's defs, and `(m/inject add3)` refused `an operator
   outside σ v1` {:op 65 :at 24} — i32.const, which σ v1 charges; requiring vs.meter.schedule too, it answered 50
   bytes (meter_inject_test's arithmetic: 30 + 5 + 10 + 5)."
  [ctx file]
  (nth (carried-step ctx file [#{} []]) 1))

(defn carried-data
  "carried_data: for each namespace of carried-chain, `(ns <ns>)`, that source's top-level value defs and its
   multi-arity defns (multi-arity-carry) — compiled in front of the file so a carried member reads its namespace's
   defs. A value def's init may call a name the link serves and no source defines (analyzer.vs ksr-head-names calls
   make-vector). MEASURED before (2026-12-04, the suite at 35c8fc3e0f6): every file requiring vs.analyzer refused at
   `Unable to resolve symbol: make-vector` (lu_noret_test, fn_self_slot_test, source_loc_test, …), and the carry then
   took the namespace's declares too, under a marker that made a declare name a symbol without making a var. Type-system
   unit N deleted that marker: the corpus spells every link-served name qualified (`vs.analyzer/make-vector`), so no
   declare is carried. The text."
  [ctx file]
  (str/join
   (map (fn [e]
          (let [ns (nth e 0)
                p (nth e 1)
                src (or (read-source ctx p) "")]
            (str "(ns " ns ")\n"
                 (memo ctx [:top-level-defs p] (fn [] (top-level-defs src)))
                 (memo ctx [:multi-arity p] (fn [] (multi-arity-carry ns src))))))
        (carried-chain ctx file))))

(defn- clj-files
  "The file and every file of its chain whose dialect is clj (alias_libs' and default_libs' `files`)."
  [ctx file]
  (vec (concat (when (= "clj" (file-dialect ctx file)) [file])
               (filter (fn [f] (and (file? ctx f) (= "clj" (file-dialect ctx f)))) (lib-chain ctx file)))))

(defn- code-lines-of [ctx files]
  (mapcat (fn [f] (rd/code-lines (or (read-source ctx f) ""))) files))

(defn js-aliases
  "THE JS ALIASES the analyzer reads a `js/` name as (analyzer_scope.vs's JS-ALIASES block): [[name \"ns/var\"] …]."
  [ctx]
  (let [src (or (read-source ctx (str (:vsroot ctx) "/src/vs/analyzer_scope.vs")) "")
        block (loop [ls (rd/source-lines src) on false out []]
                (if (empty? ls)
                  out
                  (let [l (first ls)]
                    (cond (str/starts-with? l ";; BEGIN JS-ALIASES") (recur (rest ls) true out)
                          (str/starts-with? l ";; END JS-ALIASES") (recur (rest ls) false out)
                          on (recur (rest ls) on (conj out l))
                          :else (recur (rest ls) on out)))))]
    (vec (mapcat (fn [l] (map (fn [m] [(nth m 1) (nth m 2)])
                              (re-seq #"\(= nm \"([A-Za-z0-9_$.]+)\"\) \"([a-z][a-z0-9_.-]*/[A-Za-z0-9_$!?*-]+)\"" l)))
                 block))))

(defn- composes
  "The sources a namespace composes: its lib_chain, then its own file (nil when it has none)."
  [ctx ns]
  (when-let [p (lib-path ctx ns)]
    (conj (lib-chain ctx p) p)))

(defn alias-libs
  "alias_libs, THE JS ALIASES: for each alias whose `js/<name>` the file or a Clojure-dialect library of its chain
   spells in its code (code_text: not in a comment or a string), the library's chain, then the library."
  [ctx file]
  (if-not (file? ctx file)
    []
    (let [files (clj-files ctx file)
          lines (code-lines-of ctx files)]
      (if (empty? files)
        []
        (vec (mapcat (fn [[nm q]]
                       (let [re (re-pattern (str "(^|[^A-Za-z0-9_.$/-])js/" nm "([^A-Za-z0-9_.$-]|$)"))]
                         (when (some (fn [l] (re-find re l)) lines)
                           (composes ctx (first (str/split q #"/"))))))
                     (js-aliases ctx)))))))

(def default-modules
  "THE DEFAULT MODULES (ruling D1, 2026-10-19): composed when a program spells a name of theirs."
  ["vs.atom" "vs.region"])   ; the public names (John's layering, INSPECT-SIMULATOR-PLAN U1 L2/L3; were vs.eve-disk / vs.mmap)

(defn default-libs
  "default_libs, THE DEFAULT MODULES: for each default module whose namespace the file or a Clojure-dialect library of
   its chain spells by a qualified name in its code, the module's chain, then the module."
  [ctx file]
  (if-not (file? ctx file)
    []
    (let [files (clj-files ctx file)
          lines (code-lines-of ctx files)]
      (if (empty? files)
        []
        (vec (mapcat (fn [ns]
                       (let [re (re-pattern (str "(^|[^A-Za-z0-9_.$/-])" (str/replace ns "." "\\.") "/[A-Za-z0-9_*+!?<>=-]"))]
                         (when (some (fn [l] (re-find re l)) lines)
                           (composes ctx ns))))
                     default-modules))))))
