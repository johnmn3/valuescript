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

(declare read-key own-text)

(defn scan-home
  "The folder THE SCAN CACHE is under, or nil without a home for caches in the environment (then nothing is kept).
   scan-v2: <cache>/vs/java-scan, the folder before 2026-12-26, was keyed without read-key and is not read."
  [ctx]
  (let [h (env ctx "HOME") x (env ctx "XDG_CACHE_HOME")]
    (cond x (str x "/vs/scan-v2") (and h (not= h "")) (str h "/.cache/vs/scan-v2"))))

;; THE FACTORY'S SCANS: VS's own sources are the same on every machine, so what the scans answer for them is made once, with
;; the pair (`vs build --run-core`: vs.main.java/write-factory-scans!), and shipped beside it as valuescript-run.scans: a line
;; a source, `<path in the tree> <where its part starts> <the source's size> <the answers' size>`, an empty line, then the
;; parts — the source's bytes and a line an answer, `<kind><tab><line>` (`<kind>` alone for a scan that found nothing). It
;; answers while the source holds those very bytes: an edited one is scanned as any file is, and a scan of a new kind is
;; not in it. The factory reads none (VS_LINK_CORE=1).
(def ^:private factory-notes (atom {}))   ;; a def: MEASURED 2026-12-27, a defonce of the front is no atom (`swap: not an atom`)
(defn- at-factory? [ctx] (= "1" (env ctx "VS_LINK_CORE")))
(defn- tree-name "the absolute path `p` below the tree, nil outside it" [ctx p]
  (let [v (str (:vsroot ctx) "/")] (when (str/starts-with? p v) (.slice p (.-length v) (.-length p)))))

(defn- factory-scans "{:text the file, :at {path [start size answers' size]}}, or nil" [ctx]
  (memo ctx [:factory-scans]
        (fn []
          (when-let [t (fs/read-text (or (:scans ctx) (str (:vsroot ctx) "/src/vs/kernel/wasm/valuescript-run.scans")))]
            (let [e (.indexOf t "

")]
              (when (pos? e)
                {:text t
                 :at (into {} (map (fn [l] (let [[a s n] (take-last 3 (str/split l #" "))]
                                             [(str/join " " (drop-last 3 (str/split l #" "))) [(+ e 2 (parse-long a)) (parse-long s) (parse-long n)]]))
                                   (str/split (.slice t 0 e) #"
")))}))))))

(defn- factory-answers "{kind lines} the factory answered for the text of the file at the absolute path `p`, or nil" [ctx p]
  (when-let [nm (when-not (at-factory? ctx) (tree-name ctx p))]
    (memo ctx [:factory-answers p]
          (fn []
            (when-let [[a s n] (get (:at (factory-scans ctx)) nm)]
              (let [t (:text (factory-scans ctx)) e (+ a s)]
                (when (and (<= (+ e n) (.-length t)) (= (.slice t a e) (own-text ctx p)))
                  (reduce (fn [m l]
                            (let [j (.indexOf l "	")]
                              (cond (= l "") m
                                    (neg? j) (assoc m l [])
                                    :else (update m (.slice l 0 j) (fnil conj []) (.slice l (inc j) (.-length l))))))
                          {} (str/split (.slice t e (+ e n)) #"
")))))))))

(defn- factory-note! "at the factory `ls`, the answer of the scan `kind` for the file at `p`, is noted; answers `ls`" [ctx kind p ls]
  (when (and (at-factory? ctx) (tree-name ctx p)) (swap! factory-notes assoc-in [p kind] (vec ls)))
  ls)

(defn write-factory-notes!
  "What this process noted of the files `files` (absolute), written as THE FACTORY'S SCANS into the file `to`: how many
   sources it holds."
  [ctx files to]
  (let [parts (keep (fn [p]
                      (let [t (own-text ctx p) ks (get @factory-notes p)]
                        (when (and t (seq ks))
                          [(tree-name ctx p) t
                           (str/join (mapcat (fn [[k ls]] (if (empty? ls) [(str k "
")] (map (fn [l] (str k "	" l "
")) ls))) (sort-by first ks)))])))
                    files)
        heads (loop [ps parts at 0 out []]
                (if (empty? ps)
                  out
                  (let [[nm t r] (first ps) a (.-length t) b (.-length r)]
                    (recur (rest ps) (+ at a b) (conj out (str nm " " at " " a " " b))))))]
    (when-not (fs/write-file to (str (str/join "
" heads) "

" (str/join (mapcat rest parts))))
      (throw (ex-info (str "cannot write " to) {})))
    (count heads)))

(defn- kept-lines
  "disk-lines' answer under the scan's name `kind`, `key` what the scanned text depends on beside the file."
  [ctx kind key file f]
  (let [p (fs/absolute (:pwd ctx) file)
        home (scan-home ctx)
        sig (when (and home (not= "0" (env ctx "VS_JAVA_SCAN_CACHE"))) (fs/stat-sig p))
        d (str home "/" kind)
        cf (str d "/" (str/replace p "/" "%"))
        head (str kind " " sig key)
        t (when sig (fs/read-text cf))
        i (if t (.indexOf t "\n") -1)]
    (if (and (pos? i) (= (.slice t 0 i) head))
      (let [body (.slice t (inc i) (.-length t))] (if (= body "") [] (str/split body #"\n")))
      (let [r (or (when (= key "") (get (factory-answers ctx p) kind)) (vec (f)))]
        (when sig
          (fs/mkdirs d)
          (let [tmp (str cf ".tmp")]
            (when (fs/write-file tmp (str head "\n" (str/join "\n" r))) (fs/rename tmp cf))))
        r))))

(defn own-lines
  "disk-lines for a scan `(f)` of the file's OWN text (own-text), which neither the core's surface nor the front has a part
   in: another front or core reads what was kept."
  [ctx kind file f]
  (factory-note! ctx kind (fs/absolute (:pwd ctx) file) (kept-lines ctx kind "" file f)))

(defn disk-lines
  "The lines (strings without a newline) `(f)` answers for the file `file`, kept on disk under `kind` (the scan's name
   and version: bump it with any change to the scan) keyed by the file's path, stat signature and read-key — THE SCAN CACHE
   (vs.main.java's scans, alias-libs, default-libs, java-tables) for every scan of one file's text: a file is scanned again only when it changed. VS_JAVA_SCAN_CACHE=0
   turns it off. MEASURED before (2026-12-19, gdb samples of the front, THE INCREMENTAL RUN's second launch of a
   two-line program): ~40 s a launch before its session in these scans of the Java prelude's shims — the served
   stream's decision composes the program with the stream off, so every shim file was scanned again on every launch"
  [ctx kind file f]
  (kept-lines ctx kind (read-key ctx file) file f))

(defn- path
  "The path `p` as the WASI arms read it: absolute against the context's working directory."
  [ctx p]
  (fs/absolute (:pwd ctx) p))

(defn file? [ctx p] (fs/file? (path ctx p)))
(defn directory? [ctx p] (fs/directory? (path ctx p)))

(declare core-surface-text core-surface-key core-surface? surface-requires lang-ns-src?)

(defn own-text
  "The bytes of the file at `p` as they lie on disk, or nil: what a scan of a source reads. read-source's text holds the
   default core's refer clause besides, 518 names in every library's file, of which a scan's answer takes two constants
   (surface-requires, surface-adds)."
  [ctx p]
  (let [f (path ctx p)
        rd (fn [] (fs/read-text f))]
    (if-let [sig (fs/stat-sig f)] (memo ctx [:own-text f sig] rd) (rd))))

(defn read-source
  "The bytes of the file at `p`, or nil — a source on THE DEFAULT CORE's surface with cohost.core's functions referred
   into its namespace (core-surface-text)."
  [ctx p]
  ;; kept per file and its stat signature: one compile asks for the same source again and again. MEASURED before
  ;; (2026-12-19 4:28 PM ET, usermanager's second launch, its link reused): each library file was opened 10 times and
  ;; the served stream's `namespaces` 2,407 times in the 51 s the front took before the program ran
  (let [f (path ctx p)
        rd (fn [] (when-let [t (own-text ctx p)] (core-surface-text ctx p t)))]
    (if-let [sig (fs/stat-sig f)] (memo ctx [:read-source f sig (core-surface? ctx p) (= f (:report-of ctx))] rd) (rd))))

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

(defn- served-names "every x of a `prog--x--` in the table t, x without a `--`" [t]
  (loop [p 0 out #{}]
    (let [i (str/index-of t "prog--" p)]
      (if (nil? i) out
          (let [a (+ i 6) e (str/index-of t "--" a)]
            (if (nil? e) out (recur a (conj out (.slice t a e)))))))))

(defn core-serves-ns?
  "Does the artifact's table hold `prog--<ns with . as ->--`: the core's members of a Clojure library (clojure.set's
   vs.core/prog--clojure-set--union …), which link by name for a Clojure-dialect requirer (lib_chain's grep)."
  [ctx ns]
  ;; kept only when the table is in hand: an answer without it (false) memoized under the run's memo stood for every
  ;; later, tabled, compose. MEASURED before (K6, 2026-12-08 ~9:20 PM ET): compile-file decided THE SERVED STREAM
  ;; on an untabled context, `clojure.string` was memoized unserved, resolved to Clojure's distribution under
  ;; vendor/cohost/, and the front's compile linked eve's whole stream — a 49 MB front whose start tripped form 9137
  (if-let [t (:table ctx)]
    ;; the table is read once for all: MEASURED before (2026-12-31, a new program over 144 libraries), once a namespace, 1.2 s
    (let [nm (str/replace ns "." "-")]
      (if (or (str/includes? nm "--") (str/ends-with? nm "-"))
        (memo ctx [:core-serves ns] (fn [] (not (neg? (.indexOf t (str "prog--" nm "--"))))))
        (contains? (memo ctx [:core-serves] (fn [] (served-names t))) nm)))
    false))

(defn eve-stream-has-ns?
  "eve_stream_has_ns: is the compile in hand served by THE SERVED STREAM (VS_EVE_STREAM_USE names its directory) and
   does the stream carry `ns` (a line of its `namespaces`)."
  [ctx ns]
  (if-let [d (env ctx "VS_EVE_STREAM_USE")]
    (let [f (str d "/namespaces")]
      (contains? (memo ctx [:eve-stream-ns f (fs/stat-sig (path ctx f))]
                       (fn [] (set (rd/source-lines (or (read-source ctx f) "")))))
                 ns))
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

(declare cohost-vs-roots read-dialect*)
(defn read-dialect
  "read_dialect: THE READ's dialect — \"vs\" for a file under a VS_HOST_ROOTS directory (a portable source written for
   many hosts: its :vs branches and :default), else file_dialect's answer."
  [ctx file]
  (memo ctx [:read-dialect file (env ctx "VS_HOST_ROOTS") (env ctx "VS_CLJ_ROOTS") (env ctx "VS_CLJS_ROOTS")]
        (fn [] (read-dialect* ctx file))))

(defn- read-dialect*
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
;; (XDG_CACHE_HOME or HOME), read by a front the launcher named (VS_FRONT) — for a source of the vs tree and for a
;; library's source anywhere else, but never a scratch copy (`vs -e`'s e.vs, a run's copy under TMPDIR or /tmp): it
;; has a new path every run, and one kept file a run would only grow the cache. Otherwise the answer is read, as
;; before. MEASURED before (2026-12-19 4:31 PM ET, usermanager's second launch, its link reused): its libraries' 143
;; sources lie outside the vs tree, and the front spent its first 13 s re-reading their requires
(defn- requires-kept-file [ctx a]
  (let [home (or (env ctx "XDG_CACHE_HOME") (when-let [h (env ctx "HOME")] (str h "/.cache")))
        tmp (let [t (env ctx "TMPDIR")] (if (and t (str/starts-with? t "/")) (str (str/replace t #"/+$" "") "/") "/tmp/"))]
    (when (and home (str/starts-with? home "/") (env ctx "VS_FRONT")
               (str/starts-with? a "/") (not (str/starts-with? a tmp)) (not (str/starts-with? a "/tmp/")))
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

(defn ns-requires
  "ns_requires: the namespaces the file requires, each once, in order — its ns form's :require and :use specs (read in
   its read_dialect; vs.main.read/requires), then the libraries its top-level require / use forms quote
   (vs.main.read/top-level-requires), then vs.wasm.cabi when its code holds a :require-wit clause. [] for a file that
   cannot be read. (The bash prints an empty first line when the ns form names nothing; `ns-requires-lines` keeps it.)"
  [ctx file]
  (memo ctx [:ns-requires file (= (path ctx file) (:report-of ctx))]
        (fn []
          (let [dl (read-dialect ctx file)
                a (path ctx file)
                kf (requires-kept-file ctx a)
                sig (when kf (fs/stat-sig a))
                head (when sig (str "vs-req-v1 " (front-sig ctx) " " sig " " dl (read-key ctx file)))
                kept (when head (requires-kept (fs/read-text kf) head))]
            (or kept
                (let [src (or (own-text ctx file) "")
                      py (surface-requires ctx file (fn [] (own-lines ctx (str "requires-v2-" dl) file (fn [] (rd/requires src dl)))))
                      ;; the reporter first (core-surface-text requires it last, after the names): an error in a library's
                      ;; own top-level form is reported too. MEASURED before (2026-12-26, `vs -M y.clj`, y requiring an x
                      ;; whose last form divides by zero): "RUN-TRIP form 9583 throw #error {…}"
                      py (if (= a (:report-of ctx)) (vec (sort-by (fn [n] (if (= n "vs.cohost.report") 0 1)) py)) py)
                      ans [py
                           (rd/distinct-strings
                            (concat py
                                    (own-lines ctx "toprequires-v4" file (fn [] (rd/top-level-requires src)))
                                    (when (and (str/includes? src "(:require-wit")
                                               (some (fn [l] (str/includes? l "(:require-wit")) (rd/code-lines src)))
                                      ["vs.wasm.cabi"])))]]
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
   VS host's closure) — cohost is VS's own source, as eve is (deps.edn :cohost/vendor; docs/cohost-in-vs/PLAN.md K2);
   [] without them."
  [ctx]
  ;; kept in the memo: read-dialect asks it of every library a compile reads (the key a vector, lib-roots* below)
  (memo ctx [:cohost-vs-roots (:vsroot ctx) (:pwd ctx)]
        (fn [] (vec (for [d [(str (:vsroot ctx) "/vendor/cohost-core/src") (str (:vsroot ctx) "/vendor/cohost/src")]
                          :when (directory? ctx d)]
                      (fs/cd-pwd (:pwd ctx) d))))))


;; ── THE DEFAULT CORE (docs/cohost-in-vs/PLAN.md K6) ─────────────────────────────────────────────────────────────────
;; Every program, its libraries and the tools `vs` compiles run on cohost's core.clj: a source on the surface has
;; cohost.core's public functions referred into its namespace, so a bare `map`, `reduce`, `str` is stock core.clj's
;; (vendor/cohost-core, compiled from its records: the served stream). VS keeps its macros and special forms (the
;; compiler's vocabulary; their expansions spell clojure.core/…) and the analyzer reads cohost.core as clojure.core
;; where it fuses (analyzer.vs f1-core-ns-name?: valuescript@ebbdac9e7:specs/fold-fix/cohost-parfuse/LOG.md, "clojure.core is cohost.core").
;; All of vs is on it (operator, 2026-12-05: "All of `vs` will use the core.clj surface"): every program, library and
;; tool the front composes, the front itself and `vs -e`. Off it: the families and what they are built from (vendor/eve,
;; vendor/cohost, vendor/cohost-core, the served closure list) — cohost.core cannot refer itself — ClojureScript files,
;; every LANGUAGE namespace (its ns form carries {:vs/lang true}: the language's own libraries and tools keep the
;; language's core, main's ruling d2135ad42a3), and every source under VS_CORE=vs (VS's own core, the opt-out).

(def core-surface-marker "#_:vs/default-core")

;; core.clj names cohost's emitted core leaves out (cohost.policy: their bodies are clojure.lang Java) that the language
;; serves from a shim namespace: referred, beside cohost.core's publics, into a surface source whose text names one and
;; keeps no own. Only where named, so no other program's chain carries the shim. A third item is a pattern the text has to
;; hold as well: pmap is VS's macro, which a call of it keeps (the parallel lowering knows it), and a function only where it
;; stands as a value. MEASURED before (2026-12-31, each public name of clojure.core 1.12.1 in one program): 564 of 600 known;
;; `iteration` and `(partial pmap f)` were "Unable to resolve symbol".
(def core-language-refers [["enumeration-seq" "vs.java-seqs"]
                           ["iteration" "cohost.core-rest"]
                           ["pmap" "cohost.core-rest" #"[^(a-zA-Z0-9_/*-]pmap[^a-zA-Z0-9_*-]"]])

;; THE SURFACE KEPT: a surface file's own names and ns form span (vs.main.read/own-names, ns-form-span) and cohost.core's
;; publics (core-publics) outlive the process in <cache>/vs/surf/<the path, escaped>, reused while the file's stat
;; signature and the front that read it are the same — THE REQUIRES KEPT's rule, for the surface. MEASURED before
;; (2026-12-05 8:15-8:43 PM ET, linux-x86_64, 4 cores; gdb samples of the compile's one busy thread): usermanager's
;; compile spent its serial ~28 minutes in core-surface-text → own-names / ns-form-span → strip-noise, read-forms,
;; blank-noise — every top-level form of every library on the surface (Clojure's core.clj, ring, selmer, instaparse …)
;; read char by char on every compile, and the 23,000-line emitted core read for its publics once more. Kept for any
;; absolute source but a scratch copy (VS_PROGRAM_COPY, anything under TMPDIR: a new path every run), with a cache home
;; the environment names and a front the launcher named (VS_FRONT); otherwise read, as before.
(defn- surface-kept-file [ctx a]
  (let [home (or (env ctx "XDG_CACHE_HOME") (when-let [h (env ctx "HOME")] (str h "/.cache")))]
    (when (and home (str/starts-with? home "/") (env ctx "VS_FRONT") (str/starts-with? a "/")
               (not (fs/under? a (fs/strip-one-slash (or (env ctx "TMPDIR") "/tmp"))))
               (not= a (env ctx "VS_PROGRAM_COPY")))
      (str home "/vs/surf/" (str/replace a #"/" "%")))))

(defn- surface-kept
  "The kept lines under `head` in `text` (the lines after the head), or nil when `text` is not headed so."
  [text head]
  (when text
    (let [ls (rd/source-lines text)]
      (when (and (>= (count ls) 1) (= head (nth ls 0))) (vec (rest ls))))))

(defn- surface-keep!
  "`ls` (strings, none empty, none holding a line break) kept under `head` in the file `kf`, through a rename."
  [kf head ls]
  (when (every? (fn [x] (and (string? x) (not= x "") (not (re-find #"[\n\r]" x)))) ls)
    (let [tmp (str kf "." (fs/unique))]
      (when (and (fs/mkdirs (.slice kf 0 (.lastIndexOf kf "/")))
                 (fs/write-file tmp (str head "\n" (str/join (map (fn [x] (str x "\n")) ls)))))
        (when-not (fs/rename tmp kf) (fs/unlink tmp))))))

(defn- surface-of
  "{:own :only :span} of the surface file `p` whose text is `t` (rd/own-names, rd/ns-form-span), kept (THE SURFACE
   KEPT) and once a context. Kept as lines: the span (`s e`, or `-`), the count of :only's names (or `-` for none),
   :only's names, then the own names."
  [ctx p t]
  (let [a (path ctx p)
        sig (fs/stat-sig a)]
    (memo ctx [:surface-of a sig]
          (fn []
            (let [kf (when sig (surface-kept-file ctx a))
                  head (when kf (str "vs-surf-v1 " (front-sig ctx) " " sig))
                  ls (or (when head (surface-kept (fs/read-text kf) head)) (get (factory-answers ctx a) "surface-v1"))
                  n (when (>= (count ls) 2) (if (= "-" (nth ls 1)) 0 (parse-long (nth ls 1))))
                  kept (when (and n (<= 0 n) (<= (+ 2 n) (count ls)))
                         (let [sp (nth ls 0)
                               se (when (not= "-" sp) (mapv parse-long (str/split sp #" ")))]
                           (when (or (nil? se) (and (= 2 (count se)) (every? some? se)))
                             {:span se
                              :only (when (not= "-" (nth ls 1)) (set (subvec ls 2 (+ 2 n))))
                              :own (set (subvec ls (+ 2 n)))})))]
              (when kept (factory-note! ctx "surface-v1" a ls))
              (or kept
                  (let [{:keys [own only]} (rd/own-names t)
                        span (rd/ns-form-span t)
                        ans {:own own :only only :span span}
                        ls (concat [(if span (str (nth span 0) " " (nth span 1)) "-")
                                    (if only (str (count only)) "-")]
                                   (seq only) (seq own))]
                    (factory-note! ctx "surface-v1" a ls)
                    (when (and head (= sig (fs/stat-sig a)))   ; unchanged while it was read: keep it
                      (surface-keep! kf head ls))
                    ans)))))))

(defn core-surface-on?
  "THE DEFAULT CORE is on: VS_CORE is not `vs` and the emitted core is in the tree."
  [ctx]
  (and (not= "vs" (env ctx "VS_CORE"))
       (memo ctx [:cohost-core-file (:vsroot ctx)]
             (fn [] (fs/file? (str (:vsroot ctx) "/vendor/cohost-core/src/cohost/core.vs"))))))

(defn core-surface-key
  "The surface's part of a cache key: \"\" off, else the emitted core's size and time (its publics are its function), and
   whether the program carries what writes its uncaught error down (core-surface-text's :report-of)."
  [ctx]
  (if (core-surface-on? ctx)
    (str (memo ctx [:core-surface-key (:vsroot ctx)]
               (fn [] (str " core=" (or (fs/stat-sig (str (:vsroot ctx) "/vendor/cohost-core/src/cohost/core.vs")) "-"))))
         (when (:report-of ctx) " report"))
    ""))

(defn core-surface-names
  "cohost.core's public functions and vars (vs.main.read/core-publics of the emitted core), read once per context."
  [ctx]
  (memo ctx [:core-surface-names (:vsroot ctx)]
        (fn []
          (let [a (str (:vsroot ctx) "/vendor/cohost-core/src/cohost/core.vs")
                sig (fs/stat-sig a)
                kf (when sig (when-let [f (surface-kept-file ctx a)] (str f ".pub")))
                head (when kf (str "vs-pub-v1 " (front-sig ctx) " " sig))
                kept (or (when head (surface-kept (fs/read-text kf) head)) (get (factory-answers ctx a) "publics-v1"))]
            (if (seq kept)
              (factory-note! ctx "publics-v1" a kept)
              (let [names (rd/core-publics (or (fs/read-text a) ""))]
                (when (and head (= sig (fs/stat-sig a))) (surface-keep! kf head names))   ; unchanged while read: keep it
                (factory-note! ctx "publics-v1" a names)))))))

(defn served-closure
  "The served closure list's sources (toolchain/eve-closure.txt, then the cohost family's toolchain/cohost-closure.txt:
   vs.toolchain.records/served-order), absolute, as a set."
  [ctx]
  (memo ctx [:served-closure (:vsroot ctx)]
        (fn [] (set (keep (fn [l] (let [l (str/trim l)] (when (and (not= l "") (not (str/starts-with? l "#"))) (str (:vsroot ctx) "/" l))))
                          (str/split (str (or (fs/read-text (str (:vsroot ctx) "/toolchain/eve-closure.txt")) "") "\n"
                                          (or (fs/read-text (str (:vsroot ctx) "/toolchain/cohost-closure.txt")) "")) #"\n"))))))

(defn- surface-file?
  "Is the file `p` one THE DEFAULT CORE's surface takes, whichever core this run is on."
  [ctx p]
  (let [f (program-source ctx (fs/abs-file (:pwd ctx) p))
        v (:vsroot ctx)
        under (fn [d] (str/starts-with? f (str v "/" d)))]
    (and (or (str/ends-with? f ".vs") (str/ends-with? f ".clj") (str/ends-with? f ".cljc"))
         (not (under "vendor/eve/"))
         (or (not (under "vendor/cohost/")) (under "vendor/cohost/resources/")) (not (under "vendor/cohost-core/"))
         ;; the language's own tree (<vsroot>/src: THE JAVA PRELUDE's files, vs.main.java/java-libs, and the compiler's)
         ;; is off it: the prelude is composed in front of a program's libraries, cohost's family among them, so a prelude
         ;; file that referred cohost.core called it before its forms ran. MEASURED before (K6, usermanager's compile on
         ;; the cohost-in dev image, 2026-12-08): java.io.CharArrayReader's register-class! threw `cohost.core/assoc`
         ;; (E 5 2234). The front (src/vs/main, src/vs/toolchain: K6 Stage 2) keeps its reading.
         (or (not (under "src/")) (under "src/vs/main/") (under "src/vs/toolchain/"))
         (not (contains? (served-closure ctx) f)))))

(defn core-surface?
  "Is the file `p` on THE DEFAULT CORE's surface (see above)."
  [ctx p]
  (and (core-surface-on? ctx) (surface-file? ctx p)))

(defn read-key
  "What the text read-source answers for `p` depends on beside the file itself, for a scan of that text kept on disk: on
   the surface, the front (it writes the clause), the emitted core (its publics are the clause) and, for the one file
   :report-of names, that it carries what writes its error down; \" own\" for a file that is off it because this run is on
   VS's own core; \"\" for a file never on it. MEASURED before (2026-12-26): kept
   by the file alone, the scan of a program read on the default core was taken for its text on VS's own, and vs.interop
   (59 KB) was compiled in front of a program that names no Java"
  [ctx p]
  (cond (not (surface-file? ctx p)) ""
        (core-surface-on? ctx) (str " " (if (env ctx "VS_FRONT") (front-sig ctx) "-")
                                    (core-surface-key (if (= (path ctx p) (:report-of ctx)) ctx (dissoc ctx :report-of))))
        :else " own"))

(defn- surface-of-text
  "What core-surface-text writes into the text `t` of `p` -> {:span :names :lang :report}, or nil when it leaves `t` as it is."
  [ctx p t]
  (when-not (or (str/includes? t core-surface-marker) (not (core-surface? ctx p))
                ;; a LANGUAGE namespace ({:vs/lang true}) keeps the language's core: `make-array`, `aget`, `byte` and the rest are
                ;; the language's there (main's ruling, d2135ad42a3). MEASURED before (the 12-10 collation, a surface that ignored
                ;; the marker): vs.toolchain.records' `pct` called cohost.core/make-array with one argument, RUN-TRIP form 6236
                (lang-ns-src? t))
    (let [{:keys [own only span]} (surface-of ctx p t)
          keep? (fn [n] (not (or (contains? own n) (and only (not (contains? only n))))))]
      {:span span :keep? keep?
       :lang (for [[n ns re] core-language-refers :when (and (keep? n) (str/includes? t n) (or (nil? re) (re-find re t)))] [n ns])
       ;; the program whose uncaught error the front reports (run.vs `reported`) carries what writes it down
       :report (= (path ctx p) (:report-of ctx))})))

(defn- own-surface "surface-of-text of the file `p` as it lies on disk, once a context" [ctx p]
  (let [f (path ctx p)]
    (memo ctx [:own-surface f (fs/stat-sig f) (= f (:report-of ctx))] (fn [] (surface-of-text ctx p (or (own-text ctx p) ""))))))

(defn surface-requires
  "The requires of the text read-source answers for `p`: `(own)`, those of its own text (vs.main.read/requires), then what
   the surface's clause requires. A text with no ns form is read as the clause's own (ns user …), nothing before it."
  [ctx p own]
  (if-let [s (own-surface ctx p)]
    (rd/distinct-strings (concat (when (:span s) (own)) ["cohost.core"] (map second (:lang s)) (when (:report s) ["vs.cohost.report"])))
    (own)))

(defn surface-adds
  "What the surface's clause adds to the file `p` for a scan of Java spellings -> {:ns? it is an (ns user …) form of its own,
   :refers? it refers one of `words`}, nil for a file it leaves as it is."
  [ctx p words]
  (when-let [s (own-surface ctx p)]
    (let [words (memo ctx [:surface-words words] (fn [] (filterv (set (core-surface-names ctx)) words)))]
      {:ns? (nil? (:span s)) :refers? (boolean (some (:keep? s) words))})))

(defn core-surface-text
  "The text `t` of the file `p` as THE DEFAULT CORE reads it: on the surface, `t` with cohost.core's publics referred
   — but the names the source keeps for itself (vs.main.read/own-names: its :refer-clojure :exclude, its other refers,
   its own defs; under :refer-clojure :only, only those) — by one (:require …) clause written before the ns form's
   closing bracket, or, with no ns form, by an (ns user (:require …)) ahead of the first line's text: the form
   vs.main.build writes ahead of a no-ns file (nsuser) and, unlike a top-level require, one the analyzer's ns-loaded?
   gate does not meet (cohost.core is served from its family's records, so a top-level (require 'cohost.core) raised
   'Could not locate cohost/core__init.class': MEASURED K6, `vs -e`). No newline is added, so every line keeps its
   number. A text that carries the clause already, or a source off the surface, is `t`."
  [ctx p t]
  (if-let [{:keys [span keep? lang report]} (surface-of-text ctx p t)]
    (let [names (filter keep? (core-surface-names ctx))
          refer (str "[cohost.core :refer [" (str/join " " names) "]]"
                     (str/join "" (map (fn [[n ns]] (str " [" ns " :refer [" n "]]")) lang)) (when report " [vs.cohost.report]"))]
      (if-let [[_ end] span]
        (str (.slice t 0 (dec end)) " " core-surface-marker " (:require " refer ")" (.slice t (dec end) (.-length t)))
        (let [i (if (str/starts-with? t "#!") (let [k (.indexOf t "\n")] (if (neg? k) (.-length t) (inc k))) 0)]
          (str (.slice t 0 i) "(ns user " core-surface-marker " (:require " refer ")) " (.slice t i (.-length t))))))
    t))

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

(defn clojure-dist-roots
  "Clojure's distribution beside core.clj (<vsroot>/vendor/cohost/resources/cohost/clojure-1.12.0, cohost upstream's
   resources): the root of the namespaces the core does not serve — clojure.core.protocols, clojure.walk, clojure.pprint
   … — read from Clojure's own sources, last of the roots so a namespace VS or cohost serves is never shadowed, and on
   THE DEFAULT CORE's surface like any library. [] without it. MEASURED before (2026-12-05 11:44 AM ET): usermanager's
   load stopped at \"no source for namespace clojure.core.protocols (required by auto_flatten_seq.clj)\", rc 75."
  [ctx]
  (let [d (str (:vsroot ctx) "/vendor/cohost/resources/cohost/clojure-1.12.0")]
    (if (directory? ctx d) [(fs/cd-pwd (:pwd ctx) d)] [])))

(defn lib-roots
  "lib_roots: the roots a required namespace is found under, in order — the program's own directory (VS_SOURCE_DIR),
   the project's deps.edn :paths (project-paths), VS_CLJ_ROOTS, the git libraries' roots (VS_GIT_ROOTS), <vsroot>/src, each libs/<lib>/src beside the tree, each
   vendored library under <vsroot>/vendor/cljs/, VS_CLJS_ROOTS, VS_LIB_ROOTS, then eve's (eve-vs-roots), then cohost's
   (cohost-vs-roots), then Clojure's distribution (clojure-dist-roots)."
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
                 (cohost-vs-roots ctx)
                 (clojure-dist-roots ctx)))))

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
                    ;; a namespace the core serves is never read from Clojure's distribution (clojure-dist-roots, the
                    ;; roots' last), whatever the requirer's dialect. MEASURED before (K6, the front rebuilt from this
                    ;; tree, 2026-12-08): src/vs/main's `clojure.string` resolved to the distribution's string.clj, under
                    ;; vendor/cohost/, so served-stream-reached? served the front's compile from eve's whole stream — a
                    ;; 49 MB front whose start tripped form 9133 (ArityException)
                    (and (some (fn [r] (str/starts-with? p (str r "/"))) (clojure-dist-roots ctx)) (core-serves-ns? ctx ns)) acc
                    ;; nor clojure.test: deftest, is, testing and are are the language's built-in macros (macros.vs M08)
                    ;; and their runtime the compose's own (vs1_clojure_test.vs). MEASURED before (K6, 2026-12-17): every
                    ;; test file walled, `E row fails the compile: … clojure.test/assert-expr` — the distribution's
                    ;; test.clj was composed, and its `is` called the assert-expr multimethod at macro time
                    (and (= ns "clojure.test") (some (fn [r] (str/starts-with? p (str r "/"))) (clojure-dist-roots ctx))) acc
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
  "The top-level `(def …)` forms of `src` — never defn / defmacro — and, when `decl?`, its `(declare …)` forms, each as
   top-level-forms gives it, kept when it starts `(def` then a blank, a newline or `^`, or `(declare` then a blank or a
   newline (carried_data's awk)."
  [src decl?]
  (str/join (filter (fn [b] (or (re-find #"^[ \t\n]*\(def[ \t\n^]" b)
                                (and decl? (re-find #"^[ \t\n]*\(declare[ \t\n]" b))))
                    (top-level-forms src))))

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

(defn multi-arity-carry
  "A LANGUAGE namespace's multi-arity defns as the program compiles them: `(declare …)` of every other defn of `src`
   their bodies name, then each multi-arity `(defn …)` form as top-level-forms gives it — \"\" when it has none. A
   multi-arity member has no entry a program's call binds: the call binds the member's row by name and reaches its
   trap stub (macros.vs:758, \"a multi-arity member … host-calls at every call site\"; there is no host). So the
   program compiles its own copy, and the copy calls the namespace's single-arity and variadic members by name, as any
   call does; in a language namespace the declare names them for analysis and makes no var. MEASURED before
   (2026-12-14, unit 7's probe pair P3 at 56870ce02, VS_SOURCEMAP=0): `(m/expand-if-not 'a 'b)` from a program
   requiring vs.macros → `RUN-TRIP form 17 vs.macros/expand-if-not`; the copy with `(declare -if-not2 -if-not3)` answers
   `[(if (not a) b) (if (not a) b c)]` for both arities, and the copy alone refuses `Unable to resolve symbol: -if-not2`.
   A variadic member answers without a copy (`(m/expand-thread-first 'x '(f a))` reached its body, same pair). A copy
   whose body names an alias (str/…) refuses at the program's compile, named: the carried ns form requires nothing."
  [src]
  (let [fs (top-level-forms src)
        multi (vec (filter (fn [b] (some? (multi-arity-name b))) fs))]
    (if (empty? multi)
      ""
      (let [own (set (keep (fn [b] (multi-arity-name b)) multi))
            others (set (remove (fn [nm] (contains? own nm)) (keep (fn [b] (when-let [h (defn-head b)] (nth h 0))) fs)))
            named (distinct (filter (fn [t] (contains? others t))
                                    (mapcat (fn [b] (re-seq #"[^ \t\n\r()\[\]{}\"'`,;@^~]+" b)) multi)))]
        (str (if (seq named) (str "(declare " (str/join " " named) ")\n") "")
             (str/join multi))))))

(defn- ns-form-code
  "the `(ns …)` form of `src` without its strings (ns-form-src drops its comments), or nil"
  [src]
  (let [nsf (rd/ns-form-src src)] (when (seq nsf) (str/replace (str/join "\n" nsf) #"\"([^\"\\]|\\.)*\"" ""))))

(defn lang-ns-src?
  "Does the `(ns …)` form of `src` carry `:vs/lang true`, alone in its map or among other keys — a LANGUAGE namespace
   (analyzer_scope.vs nsc-lang?), whose declares register names for analysis only (analyzer.vs vs-declare-lang)."
  [src]
  (boolean (when-let [c (ns-form-code src)] (re-find #"[ \t\r\n,{]:vs/lang[ \t\r\n,]+true[ \t\r\n,}]" c))))

(defn lang-attr
  "the attribute map a LANGUAGE namespace's carried `(ns …)` line takes from `src`: the marker, and the number mode's
   switch when the source has it — its value defs and multi-arity copies are compiled under that line, in the program"
  [src]
  (if (re-find #"[ \t\r\n,{]:vs/user-values[ \t\r\n,]+true[ \t\r\n,}]" (or (ns-form-code src) ""))
    "{:vs/lang true :vs/user-values true}"
    "{:vs/lang true}"))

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
  "carried_data: for each namespace of carried-chain, `(ns <ns>)` and that source's top-level value defs — compiled in
   front of the file so a carried member reads its namespace's defs. A LANGUAGE namespace's carry is
   `(ns <ns> {:vs/lang true})`, its declares too — a value def's init may call a name the namespace only declares
   (analyzer.vs ksr-head-names calls make-vector, which the link serves), and in a language namespace a declare names
   it for analysis and makes no var; MEASURED before (2026-12-04, the suite at 35c8fc3e0f6): every file requiring
   vs.analyzer refused at `Unable to resolve symbol: make-vector` (lu_noret_test, fn_self_slot_test, source_loc_test,
   …) — and its multi-arity defns (multi-arity-carry). The text."
  [ctx file]
  (str/join
   (map (fn [e]
          (let [ns (nth e 0)
                p (nth e 1)
                src (or (read-source ctx p) "")
                lang? (memo ctx [:lang-ns p] (fn [] (lang-ns-src? src)))]
            (str "(ns " ns (if lang? (str " " (lang-attr src)) "") ")\n"
                 (memo ctx [:top-level-defs p] (fn [] (top-level-defs src lang?)))
                 (if lang? (memo ctx [:multi-arity p] (fn [] (multi-arity-carry src))) ""))))
        (carried-chain ctx file))))

(defn- clj-files
  "The file and every file of its chain whose dialect is clj (alias_libs' and default_libs' `files`)."
  [ctx file]
  (vec (concat (when (= "clj" (file-dialect ctx file)) [file])
               (filter (fn [f] (and (file? ctx f) (= "clj" (file-dialect ctx f)))) (lib-chain ctx file)))))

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

(defn js-names-in
  "Those of the names `nms` whose `js/<name>` the text `t` spells in its code. A text without `js/` spells none, so the word is
   asked for before the code is read."
  [nms t]
  (if-not (str/includes? t "js/")
    []
    (let [ls (rd/code-lines t)]
      (vec (filter (fn [nm]
                     (let [re (re-pattern (str "(^|[^A-Za-z0-9_.$/-])js/" nm "([^A-Za-z0-9_.$-]|$)"))]
                       (some (fn [l] (re-find re l)) ls)))
                   nms)))))

(defn file-aliases "which of THE JS ALIASES al the code of the file f spells, kept on disk by own-lines (keyed by the alias list)" [ctx al f]
  (own-lines ctx (str "jsalias-v1-" (hash (str/join " " (map first al)))) f (fn [] (js-names-in (map first al) (or (own-text ctx f) "")))))

(defn alias-libs
  "alias_libs, THE JS ALIASES: for each alias whose `js/<name>` the file or a Clojure-dialect library of its chain
   spells in its code (code_text: not in a comment or a string), the library's chain, then the library."
  [ctx file]
  (if-not (file? ctx file)
    []
    (let [files (clj-files ctx file)]
      (if (empty? files)
        []
        ;; each file's answer — the aliases its code spells — kept on disk by disk-lines (keyed by the alias list), so
        ;; a launch reads no unchanged library's text. MEASURED before (2026-12-19 3:10 PM ET, gdb samples of THE
        ;; INCREMENTAL RUN's second launch of a two-line program): 5 of 14 samples were alias-libs' and default-libs'
        ;; code-lines over every library the chain holds, on every launch
        (let [al (js-aliases ctx)
              hit (set (mapcat (fn [f] (file-aliases ctx al f)) files))]
          (vec (mapcat (fn [[nm q]] (when (contains? hit nm) (composes ctx (first (str/split q #"/"))))) al)))))))

(def default-modules
  "THE DEFAULT MODULES (ruling D1, 2026-10-19): composed when a program spells a name of theirs."
  ["vs.atom" "vs.region"])   ; the public names (John's layering, INSPECT-SIMULATOR-PLAN U1 L2/L3; were vs.eve-disk / vs.mmap)

(defn modules-in
  "The default modules of which the text `t` spells a qualified name in its code; `<module>/` is asked for first."
  [t]
  (let [nms (filter (fn [ns] (str/includes? t (str ns "/"))) default-modules)
        ls (if (seq nms) (rd/code-lines t) [])]
    (vec (filter (fn [ns]
                   (let [re (re-pattern (str "(^|[^A-Za-z0-9_.$/-])" (str/replace ns "." "\\.") "/[A-Za-z0-9_*+!?<>=-]"))]
                     (some (fn [l] (re-find re l)) ls)))
                 nms))))

(defn file-modules "the default modules the code of the file f spells, kept on disk by own-lines (keyed by their list)" [ctx f]
  (own-lines ctx (str "defmods-v1-" (hash (str/join " " default-modules))) f (fn [] (modules-in (or (own-text ctx f) "")))))

(defn default-libs
  "default_libs, THE DEFAULT MODULES: for each default module whose namespace the file or a Clojure-dialect library of
   its chain spells by a qualified name in its code, the module's chain, then the module."
  [ctx file]
  (if-not (file? ctx file)
    []
    (let [files (clj-files ctx file)]
      (if (empty? files)
        []
        ;; each file's answer kept on disk, as alias-libs keeps its own
        (let [hit (set (mapcat (fn [f] (file-modules ctx f)) files))]
          (vec (mapcat (fn [ns] (when (contains? hit ns) (composes ctx ns))) default-modules)))))))
