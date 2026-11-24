;; main.vs — the `vs` command (ns vs.main): its verb table and argv, in ValueScript (BUILD-CUTOVER §3, §5a group 1).
;;
;; scripts/vs-wasm-leg's front — cli_entry, the verb table, split_file_args / cli_file_verb, unknown_option, usage,
;; version, the clj grammar (cli_clj / clj_main) and each verb's own option loop — ported. The argv is read through
;; vs.cli (tools.cli's parse-opts contract): every verb's options are vs.cli option specs, and parse-opts' errors are
;; answered with the bash's words and exit codes. The help texts are the bash's, byte for byte (`vs --help`,
;; `vs test --help`).
;;
;; (plan ctx argv) → what the command does, as data: {:exit n} with :out (stdout text) and :err (one stderr line,
;; "vs: …") for help, version, describe and every usage error; {:do <work> :verb v :file … :args … :options …} for a
;; verb whose work is a compile or a run (§5a groups 3 and 4: vs.main.run/execute does it); THE WAIT below for the
;; rest. (main ctx argv) prints a plan, or executes it, and answers the exit code.
;;
;; PROGRAM ARGUMENTS. The tokens after a program's file are the program's but `-q`, `--quiet` and `--`, which the
;; bash's split_file_args drops there too (its header's PROGRAM ARGUMENTS says verbatim; the code is what runs:
;; `vs run f.vs a -- -- b` gives ("a" "b") from both, measured 2026-11-23). Before the file, `--` still ends the options
;; (the next token is the file) and `-q` is accepted and changes nothing.
;;
;; THE WORK (§5a groups 3, 4 and 5): compile (and `--print-sources`), run, `<file>.vs`, eval, -e, count, detranspile,
;; dwarf, src, src!, the clj grammar's script / stdin / -e runs and test are done by vs.main.run (vs.main.test for test)
;; on the native engine (vs.main.build: every program the bash ran under wasmtime runs as `<aot> … <module>` through
;; the vs.host bridge). Three argvs are the front's own children, never typed: `--test-one <file> <result> <dir>
;; <timeout> <core>` (a --jobs file) and `--compile-windowed` / `--compile-core <file>` (a bounded compile) — the
;; bash's test_one subshell and `vs-wasm-leg --compile-windowed`; through bin/vs the bash calls them unknown options.
;;
;; THE WAIT (exit 69, sysexits' EX_UNAVAILABLE; no exit code of the bash's table is 69). A verb whose work is a host
;; the front launches — mesh, edit, inspect and the REPL (group 6: the REPL's engine is repl/vs-repl, Python) — is
;; parsed and checked as the bash checks it (its usage errors keep the bash's codes), then answered by a stub that
;; names the group of BUILD-CUTOVER §5a that ports the work.
;;
;; Differences from the bash, each deliberate: (1) the front's own children (above); (2) tools.cli's spellings are
;; accepted where the bash's loops took only the spaced one — `-o out.wasm` and `-oout.wasm`, `--port 8000` and
;; `--port=8000`, `-vj2` a cluster — and an unknown option inside a cluster is named alone (`-x` of `-vx`, where the
;; bash names `-vx`); (3) `vs compile` refuses a second file and an unknown option after the file (the bash compiled
;; the first file and dropped the rest).
;; A user namespace (Clojure's model).

(ns vs.main
  "The `vs` command in ValueScript: the verb table and argv through vs.cli (BUILD-CUTOVER §5a group 1)."
  (:require [clojure.string :as str]
            [vs.cli :as cli]
            [vs.main.compose :as compose]
            [vs.main.fs :as fs]
            [vs.main.run :as run]))

;; ── the context ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn context
  "The front's context: the vs tree at `vsroot`, the working directory `pwd`, the environment `env` ({name value};
   an empty value is unset, as bash's ${X:-} reads it), and the memo of answers already read (vs.main.compose/memo:
   a file's SHA-256, the native object of a module, a namespace's path). MEASURED before (2026-11-23 9:40 PM EST):
   without it the compile's validation dereferenced no memo — a NullPointerException after every link."
  [vsroot pwd env]
  {:vsroot vsroot :pwd pwd :env (or env {}) :memo (atom {})})

(def env-names
  "The environment variables the front and its composition read."
  ["HOME" "PATH" "XDG_CONFIG_HOME" "XDG_CACHE_HOME" "WASMTIME_BIN" "VALUESCRIPT_PATH" "VALUESCRIPT_CORE_PATH"
   "VS_TEST_DIR" "VS_TEST_JOBS" "VS_TEST_LEGS" "VS_TEST_RECEIPT" "VS_SRC_EVAL_ON_SAVE"
   "VS_SOURCE_DIR" "VS_CLJ_ROOTS" "VS_CLJS_ROOTS" "VS_LIB_ROOTS" "VS_GIT_ROOTS" "VS_HOST_ROOTS" "VS_EVE_ROOT"
   "VS_PROGRAM_COPY" "VS_PROGRAM_SOURCE" "VS_RUN_COPY" "VS_EVE_STREAM_USE" "LIB_CHAIN_SKIP"
   ;; groups 3 and 4: the compile and the run
   "TMPDIR" "VS_AOT" "VS_HOME" "VS_COMPILE_CACHE" "VS_COMPILE_VALIDATE" "VS_COMPILE_WINDOW_BYTES"
   "VS_COMPILE_WINDOW_SLICE" "VS_COMPILE_JOBS" "VS_LINK_CORE" "VS_SOURCEMAP" "VS_SOURCEMAP_FILE" "VS_SOURCEMAP_SOURCE"
   "VS_UNRESOLVED" "VS_REPL" "VS_EVE_STREAM" "VS_CORE_MODULES_CACHE" "VS_JAVA_SRC" "VS_JAVA_QUOTED" "VS_SRC_CACHE"
   "VS_SRC_INDEX_BUDGET" "VS_SRC_INDEX_JOBS" "VS_UNI_FRAME" "VS_ROW_TRACE" "VS_F1" "VS_F3a" "VS_F3b" "VS_F3c" "VS_F3d"
   "VS_F3e" "VS_F3f" "VS_F3h" "VS_F3r" "VS_F3j" "VS_RUNG" "VS_F2" "VS_F4" "VS_F5" "VS_F5_TRACE" "VS_F5_SPLICE"
   "VS_TUPLE" "VS_STAB_VEC" "VS_LINEVIEW" "VS_F6" "VS_F6_FWD" "VS_F6_LINES" "VS_ROW" "VS_BYTEROW"
   ;; THE DEFAULT MESH's count and its one-thread conditions (run_default_mesh); THE MESH LINK's switch (the cache key)
   "VS_WORKERS" "VS_INLINING" "VS_LINK_MESH" "VS_LIB_STREAM" "VS_LIB_STREAM_MIN"
   ;; THE MACRO ROUTE (compile-session, BUILD-CUTOVER §5 C4): the session's image, its route switches, its embedder, its
   ;; scratch kept or its dump moved
   "VS_CLI_SESSION_IMAGE" "VS_CLI_COMPILE" "VS_CLI_HOST" "VS_EVE_STREAM_SESSION" "VS_EMBED" "VS_SESSION_KEEP"
   "VS_SESSION_DUMP_TO" "VS_SESSION_DUMP_MAP"
   ;; THE RUN ENGINE (vs.main.build/run-engine, program-argv, interp): the tier, the promotion threshold, the
   ;; interpreter. MEASURED absent before (2026-11-24 11:00 AM ET): `VS_RUN_ENGINE=native vs run` ran vs-interp
   ;; (strace: the run's execve), the switch read by build.vs never reaching the front
   "VS_RUN_ENGINE" "VS_PROMOTE" "VS_INTERP"
   ;; group 5: the test runner
   "VS_FRONT" "VS_TEST_TIMEOUT" "VS_TEST_UP1_CMD" "VS_TEST_UP1_RECEIPT" "VS_TEST_EVAL_PARITY_CMD"])

(defn- env [ctx k] (let [v (get (:env ctx) k)] (when (and v (not= v "")) v)))

(defn- path [ctx p] (fs/absolute (:pwd ctx) p))

(defn artifact
  "ARTIFACT: VALUESCRIPT_PATH, else <vsroot>/src/vs/kernel/wasm/valuescript.wasm."
  [ctx]
  (or (env ctx "VALUESCRIPT_PATH") (str (:vsroot ctx) "/src/vs/kernel/wasm/valuescript.wasm")))

(defn core-path
  "CORE: VALUESCRIPT_CORE_PATH, else valuescript-core.wasm beside the artifact."
  [ctx]
  (or (env ctx "VALUESCRIPT_CORE_PATH") (str (fs/dirname (artifact ctx)) "/valuescript-core.wasm")))

;; ── the texts ────────────────────────────────────────────────────────────────────────────────────────────────────────

(def usage-text
  "`vs --help`: vs-wasm-leg usage, byte for byte."
  "usage:
  vs run [--workers N] <file.vs> [args…]
                                        compile and link the program through valuescript.wasm, then run it on
                                        N workers (default: one a core; --workers 1 or VS_WORKERS=1 runs it on one
                                        thread; a program the mesh cannot take runs on one thread, said on stderr);
                                        the working directory preopened at /; the args are the program's own,
                                        bound to *command-line-args*
  vs <file.vs>                          the same
  vs eval <file.vs>                     run the program (as vs run), then print its last value
  vs -e | --eval '<form>' [-q]          eval an inline form
  vs count <file.vs>                    print the number of top-level forms
  vs compile <file.vs> [-o | --out <out.wasm>] [--sourcemap] [--debug] [--validate] [--repl | --no-repl]
                                        the artifact's compile verb (contract: scripts/vs-wasm-leg --help);
                                        the module carries its source map; --sourcemap embeds the source's text;
                                        --debug attaches the program's <stem>.names as a name section;
                                        every compile has wasmtime validate the linked module (the default,
                                        since 2026-10-14; --validate is accepted) and names a refused
                                        function (exit 66; VS_COMPILE_VALIDATE=0 turns the check off); --repl (or VS_REPL=1, or
                                        ^{:vs/repl true} on the ns name) carries the REPL: eval, load-string,
                                        load-file, macroexpand at run time, and a REPL on stdin after the
                                        program's forms when run with VS_REPL_ATTACH=1; --no-repl (VS_REPL=0)
                                        compiles the same source static
  vs detranspile <module.wasm> [-o <out>] [--map | --mappings | --dsl]
                                        a compiled module read back through its source map: the source's text
                                        (a --sourcemap compile), the map's JSON, or its mappings one a line;
                                        a module that embeds no text (any wasm) as wasm DSL (wasm2wat on PATH)
  vs dwarf <module.wasm> [-o <out.wasm>] [--comp-dir <dir>]
                                        DWARF line tables derived from the module's source map
  vs test [-v] [--jobs N] [--rebank] [--list] [pattern…]
                                        the .vs suite under test/, one artifact run per file; --jobs N files at
                                        a time; no pattern = the suite plus two legs (up1-smoke, eval-parity);
                                        --rebank rewrites the receipt from a full green run (vs test --help)
  vs mesh <file.vs> [--host embed | wasmtime | node] [--workers N] [-- args…]
                                        run the program on the worker mesh: compiled (as vs compile), rewired
                                        for threads by wasm-threads/transform.py, run on N worker threads over one
                                        shared memory by a mesh host -- embed (default): the C embedder,
                                        term/hosts/c/vs-embed mesh (built on first use); wasmtime: term/hosts/
                                        wasmtime/vs-mesh (python3 + the published `wasmtime` package); node:
                                        wasm-threads/mesh.mjs. A repeat run of an unchanged program on embed is
                                        served from THE MESH RUN CACHE (no compile, no transform; VS_MESH_RUN_CACHE=0
                                        off). N defaults to the online CPU count. Exits with the program's code
                                        (134 a trap, 1 a host failure)
  vs edit [--debug] [--browser | --dom] [--port <n>] [--no-open] <file>
                                        edit <file> in Veil, the code editor: on this terminal, or in a browser
                                        (xterm.js); every edit is saved as it is made · C-q quit · C-z undo;
                                        --debug runs the editor with its names attached (named backtraces);
                                        --dom: Veil's own page instead (Ctrl+S saves) — it runs out of memory
                                        within a few dozen keystrokes
  vs src <file> [<name> [path…]]        list a file's defs, print one (or the node at a path in it);
  vs src find|refs|callers|overview|history …   search, references, call sites, namespaces, versions
  vs src! <file> <name> [path…] -- <src> | --remove   replace or remove; also assoc-in, dissoc, update-in,
                                        --eval, rename!, insert!, undo! (vs src --help: all sixteen)
  vs                                    start the REPL (the engine under vs/repl/); so do `vs -M -r` and `vs --repl`
  vs -Sdescribe                         print the shell's describe EDN — versions, config files, cache dirs,
                                        the artifact, the sister's load state — without booting anything
  vs -M [-e '<form>' | -i <file.vs>]… [<file.vs> | -] [args…]
                                        the clj grammar over the same machinery: the init forms and files
                                        run in order (an -e form's last value prints, as `vs -e` prints),
                                        then the script — or a script read from stdin for `-` — with its
                                        args bound to *command-line-args*. With no script, -e forms run
                                        and the shell exits; with neither, the REPL starts. Spellings the
                                        deps resolver or the TeaVM sister own (-Sdeps, -Spath, -X, -T, -m,
                                        --report, -J…) are refused by name, never silently swallowed
  vs -h | --help | -?                   this text
  vs -V | --version                     the version
Every verb executes through src/vs/kernel/wasm/valuescript.wasm. Any other verb or option exits 2.
")

(def test-usage-text
  "`vs test --help`: vs-wasm-leg test_usage, byte for byte."
  "usage: vs test [-v | --verbose] [-j N | --jobs N] [--rebank] [--list] [pattern…]
  the .vs suite under test/ (VS_TEST_DIR overrides), one artifact run per file; patterns are ERE over the path
  -v, --verbose   print every file's verdict line (default: every one but PASS)
  -j N, --jobs N  run N files at a time (default VS_TEST_JOBS, else 1); the verdict lines print in discovery order and
                  every file's verdict is the serial run's
  --list          print the files the suite would run, one a line, and exit 0
  --rebank        run the WHOLE suite (no pattern) and, only when it ends fail=0 walled=0 with both legs PASS, rewrite
                  the receipt (vs/.vs-test-receipt.json, VS_TEST_RECEIPT overrides) from that run; a red run exits 1
                  and leaves the receipt as it was
  a run with no pattern over the tree's own suite (VS_TEST_DIR unset; VS_TEST_LEGS=0 skips, =1 forces over VS_TEST_DIR) ends
  with two LEGS after the files, named in the summary:
    up1-smoke     test/up1-conformance/run --smoke, its verdicts checked against the pinned receipt
    eval-parity   vs/test/eval-parity/run, `vs -e` / `vs eval` against the banked answers (diff = 0)
  summary: VS-TEST: files=N pass=P fail=F walled=W [up1-smoke=PASS|FAIL eval-parity=PASS|FAIL]; exit 0 only when
  F = W = 0, N > 0 and every leg that ran is PASS
")

(defn version
  "The version package.json names: the first line holding `\"version\": \"<v>\"` (sed's
   `s/.*\"version\": *\"\\([^\"]*\\)\".*/\\1/p | head -1`); \"\" when none does."
  [ctx]
  (let [text (or (fs/read-text (path ctx (str (:vsroot ctx) "/package.json"))) "")]
    (or (some (fn [l] (second (re-matches #".*\"version\": *\"([^\"]*)\".*" l))) (str/split-lines text)) "")))

(defn- edn-str
  "bash edn_str: the string quoted, its backslashes and double quotes escaped."
  [s]
  (str "\"" (-> s (str/replace "\\" "\\\\") (str/replace "\"" "\\\"")) "\""))

(defn- command-v
  "bash `command -v <w>`: <w> itself when it names a file by a path (it holds a `/`), else the first PATH directory's
   <w> that is a file; nil when none is. (WASI carries no mode bits: a file is taken as executable.)"
  [ctx w]
  (if (str/includes? w "/")
    (when (fs/file? (path ctx w)) w)
    (some (fn [d] (let [p (str (if (= d "") "." d) "/" w)] (when (fs/file? (path ctx p)) p)))
          (str/split (or (env ctx "PATH") "") #":"))))

(defn describe-edn
  "`vs -Sdescribe`: the shell's describe EDN — stock clj's key shape first, then the vs runtime's facts (bash
   describe_edn); printed without booting anything."
  [ctx]
  (let [home (or (env ctx "HOME") "")
        cfg-user (str (or (env ctx "XDG_CONFIG_HOME") (str home "/.config")) "/clojure/deps.edn")
        cache (str (or (env ctx "XDG_CACHE_HOME") (str home "/.cache")) "/vs/compile")
        art (artifact ctx)
        wm (or (command-v ctx (or (env ctx "WASMTIME_BIN") "wasmtime")) "absent")
        pwd (:pwd ctx)
        v (:vsroot ctx)]
    (str "{:version " (edn-str (version ctx)) "\n"
         " :config-files [" (edn-str (str v "/deps.edn")) " " (edn-str cfg-user) " " (edn-str (str pwd "/deps.edn")) "]\n"
         " :config-user " (edn-str cfg-user) "\n :config-project " (edn-str (str pwd "/deps.edn")) "\n"
         " :install-dir " (edn-str v) "\n :cache-dir " (edn-str cache) "\n"
         " :artifact " (edn-str art) "\n :artifact-present " (if (fs/file? (path ctx art)) "true" "false") "\n"
         " :core " (edn-str (core-path ctx)) "\n :wasmtime " (edn-str wm) "\n"
         " :sister :unloaded\n :repl " (edn-str (str v "/repl/vs-repl")) "}\n")))

;; ── answers ──────────────────────────────────────────────────────────────────────────────────────────────────────────

(def wait-exit
  "THE WAIT's exit code (sysexits EX_UNAVAILABLE): the verb's work waits on its §5a group."
  69)

(defn- die
  "bash die: `vs: <msg>` on stderr, exit `code` (2 when none is given)."
  ([msg] (die msg 2))
  ([msg code] {:exit code :err (str "vs: " msg)}))

(defn- unknown-option [o] (die (str "unknown option '" o "' (see `vs --help`)")))

(def ^:private waits-on
  {:compile "the compiler in the running image (§5a group 3, the compile)"
   :run "the compiler in the running image and the linked program's run (§5a groups 3 and 4)"
   :count "the reader in the running image (§5a group 3)"
   :test "the test runner over the compile and the run (§5a group 5)"
   :tool "a toolchain program compiled and run in the image (§5a groups 3 and 4)"
   :repl "the REPL's engine, repl/vs-repl (Python), a host §5a group 6 ports"
   :host "the front's host processes, ported to C (§5a group 6), and the compile (group 3)"})

(defn- wait
  "THE WAIT: the parsed verb, answered by a stub that names what its work waits on."
  [verb kind m]
  (merge {:exit wait-exit :verb verb
          :err (str "vs: " verb ": waits on " (get waits-on kind) " (docs/chicory-selfhost/BUILD-CUTOVER.md §5a)")}
         m))

(defn- repl
  "launch_repl: the REPL engine (<vsroot>/repl/vs-repl) — absent, exit 1, named; else THE WAIT."
  [ctx]
  (let [r (str (:vsroot ctx) "/repl/vs-repl")]
    (if (fs/file? (path ctx r))
      (wait "repl" :repl {})
      (die (str "the REPL launcher is absent: " r) 1))))

;; ── options through vs.cli ───────────────────────────────────────────────────────────────────────────────────────────

(def ^:private quiet-spec ["-q" "--quiet" "accepted; changes nothing"])

(defn- unquote-str
  "The text of a string pr-str quoted (tools.cli's error messages name the option so)."
  [q]
  (-> (subs q 1 (dec (count q))) (str/replace "\\\"" "\"") (str/replace "\\\\" "\\")))

(defn- parse
  "vs.cli/parse-opts of `args` over `specs`, its first error answered as the bash answers it: an unknown option
   with unknown_option's words, a missing argument with `needs` — {option-id message}. [nil parsed] or [answer nil]."
  ([args specs needs] (parse args specs needs false))
  ([args specs needs in-order]
   (let [r (cli/parse-opts args specs :in-order in-order :no-defaults true)
         e (first (:errors r))]
     (cond
       (nil? e) [nil r]
       (str/starts-with? e "Unknown option: ")
       [(unknown-option (unquote-str (subs e (count "Unknown option: ")))) nil]
       (str/starts-with? e "Missing required argument for ")
       (let [opt (first (str/split (unquote-str (subs e (count "Missing required argument for "))) #" "))
             spec (some (fn [s] (when (or (= opt (nth s 0)) (str/starts-with? (or (nth s 1) "") (str opt " "))) s)) specs)
             id (when spec (keyword (second (re-find #"^--(?:\[no-\])?([^ =]+)" (nth spec 1)))))]
         [(die (get needs id e)) nil])
       :else [(die e) nil]))))

(defn- digits? [s] (boolean (re-matches #"[0-9]+" s)))

;; ── the file verbs: run, eval, count (split_file_args, cli_file_verb) ────────────────────────────────────────────────

(defn- split-file-args
  "split_file_args: [answer nil] or [nil {:file f :args program-args :workers w}] — options (-q, and for `run`
   `--workers N`, THE DEFAULT MESH's count) up to the file, `--` making the next token the file, then every token after
   the file the program's but -q / --quiet and `--` (the bash drops them there too). An empty token is no file."
  [mode args]
  (loop [as (seq args) file nil pargs [] dd false wnext false workers nil]
    (if (empty? as)
      (cond
        wnext [(die "run: --workers needs a count") nil]
        (and (= mode "count") (seq pargs)) [(die "`vs count` takes one program file and no program arguments") nil]
        :else [nil {:file file :args pargs :workers workers}])
      (let [a (first as) r (rest as) set (fn [x] (when-not (= x "") x))]
        (cond
          wnext (recur r file pargs dd false a)
          file (recur r file (if (contains? #{"-q" "--quiet" "--"} a) pargs (conj pargs a)) dd false workers)
          dd (recur r (set a) pargs dd false workers)
          (= a "--") (recur r file pargs true false workers)
          (contains? #{"-q" "--quiet"} a) (recur r file pargs dd false workers)
          (= a "--workers") (if (= mode "run") (recur r file pargs dd true workers) [(unknown-option a) nil])
          (str/starts-with? a "-") [(unknown-option a) nil]
          :else (recur r (set a) pargs dd false workers))))))

(defn- file-verb
  "cli_file_verb: `vs run|eval|count <file.vs> [args…]` (and `vs <file.vs> …`); for `run`, run_default_mesh's count
   checked (--workers, else VS_WORKERS: digits, at least 1) — the count itself is the run's (vs.main.run)."
  [ctx mode args]
  (let [[a r] (split-file-args mode args)
        w (when (= mode "run") (or (when-not (= "" (:workers r)) (:workers r)) (env ctx "VS_WORKERS")))]
    (cond
      a a
      (nil? (:file r)) (die (str mode ": no program file (`vs " mode " <file.vs>`)"))
      (not (fs/file? (path ctx (:file r))))
      (die (if (str/ends-with? (:file r) ".vs")
             (str "no such program file: " (:file r))
             (str "no such program file: " (:file r) " — `vs " mode "` takes a .vs file")))
      (and w (or (not (digits? w)) (= w "0"))) (die (str "run: --workers is a count >= 1, not '" w "'"))
      :else (merge {:do (keyword mode) :verb mode} (dissoc r :workers) (when (= mode "run") {:workers w})))))

;; ── -e (cli_eval_form) ───────────────────────────────────────────────────────────────────────────────────────────────

(defn- eval-form
  "cli_eval_form: `vs -e '<form>' [-q] [-- args…]` — the form, then -q, then `--` and the program's arguments."
  [args]
  (if (empty? args)
    (die "-e needs a form (`vs -e '(+ 1 2)'`)")
    (let [[form & more] args
          [opts tail] (split-with (fn [x] (not= x "--")) more)
          [a r] (parse (vec opts) [quiet-spec] {})]
      (cond
        a a
        (seq (:arguments r)) (die "-e takes one form and no program arguments (program arguments follow `--`)")
        :else {:do :eval-form :verb "-e" :form form :args (vec (rest tail))}))))

;; ── compile ──────────────────────────────────────────────────────────────────────────────────────────────────────────

(def compile-specs
  "`vs compile <file.vs> [-o | --out <out.wasm>] [--aot] [--sourcemap] [--debug] [--validate] [--repl | --no-repl]`"
  [["-o" "--out PATH" "the output module (default <stem>.wasm beside the source)"]
   [nil "--aot" "also precompile the module into <out>.cwasm"]
   [nil "--sourcemap" "embed the source's text in the module's source map"]
   [nil "--debug" "attach the program's names as a name section"]
   [nil "--validate" "have wasmtime validate the linked module (the default)"]
   [nil "--repl" "carry the REPL (THE REPL MODE)"]
   [nil "--no-repl" "compile the source static"]
   [nil "--print-sources" "print every source the compile composes, the file last, and compile nothing"]
   quiet-spec])

(defn- compile-verb
  "cli_compile's argv: the options anywhere, then one program file."
  [ctx args]
  (let [[a r] (parse args compile-specs {:out "compile: -o needs a path"})]
    (cond
      a a
      (empty? (:arguments r)) (die "compile: no program file (`vs compile <file.vs> [-o <out.wasm>]`)")
      (next (:arguments r)) (die "compile: one program file (`vs compile <file.vs> [-o <out.wasm>]`)")
      (not (fs/file? (path ctx (first (:arguments r))))) (die (str "no such program file: " (first (:arguments r))))
      :else
      (let [file (first (:arguments r))
            stem (let [b (fs/basename file)
                       i (loop [i (dec (.-length b))] (cond (neg? i) -1 (= 46 (.charCodeAt b i)) i :else (recur (dec i))))]
                   (if (neg? i) b (.slice b 0 i)))
            dest (or (:out (:options r)) (str (fs/cd-pwd (:pwd ctx) (fs/dirname file)) "/" stem ".wasm"))
            names (str (if (str/ends-with? dest ".wasm") (.slice dest 0 (- (.-length dest) 5)) dest) ".names")
            same (some (fn [w] (when (= (path ctx w) (path ctx file)) w)) [dest names])]
        (if same
          (die (str "compile: the output " same " is the source " file))
          (if (:print-sources (:options r))
            {:do :print-sources :verb "compile" :file file}
            {:do :compile :verb "compile" :file file :out dest :options (:options r)}))))))

;; ── detranspile, dwarf ───────────────────────────────────────────────────────────────────────────────────────────────

(def detranspile-specs
  "`vs detranspile <module.wasm> [-o <out>] [--map | --mappings | --dsl]`"
  [["-o" "--out PATH" "write the reading to <out>"]
   [nil "--map" "the source map's JSON"]
   [nil "--mappings" "the mappings, one a line"]
   [nil "--dsl" "the module as wasm DSL"]
   quiet-spec])

(def dwarf-specs
  "`vs dwarf <module.wasm> [-o <out.wasm>] [--comp-dir <dir>]`"
  [["-o" "--out PATH" "the module with DWARF (default <stem>.dwarf.wasm)"]
   [nil "--comp-dir DIR" "the compilation directory the DWARF names"]
   quiet-spec])

(defn- module-verb
  "cli_detranspile / cli_dwarf's argv: the options, then exactly one module that exists."
  [ctx verb specs needs one]
  (fn [args]
    (let [[a r] (parse args specs needs)]
      (cond
        a a
        (not= 1 (count (:arguments r))) (die (str verb ": one module (`" one "`)"))
        (not (fs/file? (path ctx (first (:arguments r))))) (die (str "no such module: " (first (:arguments r))))
        :else {:do (keyword verb) :verb verb :file (first (:arguments r)) :options (:options r)}))))

;; ── test ─────────────────────────────────────────────────────────────────────────────────────────────────────────────

(def test-specs
  "`vs test [-v | --verbose] [-j N | --jobs N] [--rebank] [--list] [pattern…]`"
  [["-v" "--verbose" "print every file's verdict line"]
   ["-j" "--jobs N" "run N files at a time"]
   [nil "--rebank" "run the whole suite and rewrite the receipt from a green run"]
   [nil "--list" "print the files the suite would run"]
   ["-h" "--help" "this text"]])

(defn- test-verb
  "test_mode's argv: its options and patterns, checked as the bash checks them before any file is discovered."
  [ctx args]
  (let [r (cli/parse-opts args test-specs :no-defaults true)
        e (first (:errors r))
        bad (when e (if (str/starts-with? e "Unknown option: ") (unquote-str (subs e (count "Unknown option: "))) nil))
        o (:options r)
        dir (or (env ctx "VS_TEST_DIR") (str (:vsroot ctx) "/test"))
        jobs (or (:jobs o) (env ctx "VS_TEST_JOBS") "1")
        pats (:arguments r)]
    (cond
      bad (die (str "test: unknown option '" bad "' (`vs test [-v] [--jobs N] [--rebank] [--list] [pattern…]`; --help)"))
      e (let [opt (re-find #"-j|--jobs" e)] (die (str "test: " opt " needs a number (`vs test --jobs N`)")))
      (:help o) {:exit 0 :out test-usage-text}
      (or (not (digits? jobs)) (= 0 (parse-long jobs))) (die (str "test: --jobs takes a positive number, not '" jobs "'"))
      (not (fs/directory? (path ctx dir))) (die (str "test: no test directory at " dir " (VS_TEST_DIR overrides)"))
      (and (:rebank o) (seq pats)) (die "test: --rebank banks the whole suite — no pattern")
      (and (:rebank o)
           (or (= "0" (get (:env ctx) "VS_TEST_LEGS"))
               (and (env ctx "VS_TEST_DIR") (not= "1" (get (:env ctx) "VS_TEST_LEGS")))))
      (die "test: --rebank banks the whole suite with both legs (VS_TEST_LEGS=0 skips them; over a VS_TEST_DIR the legs need VS_TEST_LEGS=1)")
      (and (:rebank o) (env ctx "VS_TEST_DIR") (not (env ctx "VS_TEST_RECEIPT")))
      (die "test: --rebank with VS_TEST_DIR set needs VS_TEST_RECEIPT (a receipt of another tree is never banked as this one's)")
      :else {:do :test :verb "test" :options o :patterns (vec pats) :dir dir :jobs jobs})))

;; ── mesh, edit, inspect ──────────────────────────────────────────────────────────────────────────────────────────────

(def mesh-specs
  "`vs mesh <file.vs> [--host embed | wasmtime | node] [--workers N] [-- args…]`"
  [[nil "--host HOST" "embed (default), wasmtime or node"]
   [nil "--workers N" "worker threads (default: the online CPUs)"]
   quiet-spec])

(defn- mesh-verb
  "cli_mesh's argv: the options and one program file, then `--` and the program's arguments."
  [ctx args]
  (let [[opts tail] (split-with (fn [x] (not= x "--")) args)
        [a r] (parse (vec opts) mesh-specs {:host "mesh: --host needs embed, wasmtime or node"
                                            :workers "mesh: --workers needs a count"})
        o (:options r)]
    (cond
      a a
      (next (:arguments r)) (die "mesh: one program file (`vs mesh <file.vs> [-- args…]`)")
      (empty? (:arguments r)) (die "mesh: no program file (`vs mesh <file.vs> [--host embed|wasmtime|node] [--workers N]`)")
      (not (fs/file? (path ctx (first (:arguments r))))) (die (str "no such program file: " (first (:arguments r))))
      (not (contains? #{"embed" "wasmtime" "node"} (or (:host o) "embed")))
      (die (str "mesh: --host is embed, wasmtime or node, not '" (:host o) "'"))
      (and (:workers o) (or (not (digits? (:workers o))) (= 0 (parse-long (:workers o)))))
      (die (str "mesh: --workers is a count >= 1, not '" (:workers o) "'"))
      :else (wait "mesh" :host {:file (first (:arguments r)) :options o :args (vec (rest tail))}))))

(def edit-specs
  "`vs edit [--debug] [--browser | --dom] [--port <n>] [--no-open] <file>`"
  [[nil "--debug" "run the editor with its names attached"]
   [nil "--browser" "serve the editor to a browser (xterm.js)"]
   [nil "--dom" "serve Veil's own page"]
   [nil "--port N" "the port to serve on (default: any free port)"]
   [nil "--no-open" "do not open the page"]
   quiet-spec])

(defn- edit-verb
  "cli_edit's argv: the options and one file."
  [ctx args]
  (let [[a r] (parse args edit-specs {:port "edit: --port needs a number"})
        files (:arguments r)
        port (or (:port (:options r)) "0")]
    (cond
      a a
      (next files) (die "`vs edit` takes one file")
      (empty? files) (die "edit: no file (`vs edit [--browser | --dom] <file>`)")
      (fs/directory? (path ctx (first files))) (die (str "edit: " (first files) " is a directory — `vs edit` edits one file"))
      (not (digits? port)) (die (str "edit: --port takes a number, not '" port "'"))
      (nil? (fs/cd-pwd (:pwd ctx) (fs/dirname (first files)))) (die (str "edit: no such directory: " (fs/dirname (first files))))
      :else (wait "edit" :host {:file (first files) :options (:options r)}))))

(def inspect-specs
  "`vs inspect [--port <n>] [--no-open]`"
  [[nil "--port N" "the port to serve on (default: a free port)"]
   [nil "--no-open" "do not open the browser"]
   quiet-spec])

(defn- inspect-verb
  "cli_inspect's argv: its options, no file."
  [ctx args]
  (let [[a r] (parse args inspect-specs {:port "inspect: --port needs a number"})
        port (or (:port (:options r)) "0")]
    (cond
      a a
      (seq (:arguments r)) (die "`vs inspect` takes no file (`vs inspect [--port <n>] [--no-open]`)")
      (not (digits? port)) (die (str "inspect: --port takes a number, not '" port "'"))
      :else (wait "inspect" :host {:options (:options r)}))))

;; ── THE UI HOSTS (BUILD-CUTOVER §5a group 6): what edit, the REPL and mesh launch, natively ──────────────────────────
;; Each function answers the argv of the host process a verb execs once its programs are compiled (§5a group 3) — the
;; native hosts, no python3: the terminal host spike/chicory-selfhost/aot/out/vs-term (vs-load --term), the browser
;; host's server term/hosts/browser/serve.vs and the REPL's host repl/host.vs, each run by the native launcher vs-aot
;; with the vs.host bridge on, and the mesh's C embedder. The verbs above still answer THE WAIT; their run (group 4)
;; calls these. Measured against the Python hosts they replace: the commits of wip/ui-hosts, e543c274c3 on.

(defn native-tool
  "<vsroot>/spike/chicory-selfhost/aot/out/<name>: the native tools aot/build.c builds (vs-aot, vs-load, vs-term)."
  [ctx name]
  (str (:vsroot ctx) "/spike/chicory-selfhost/aot/out/" name))

(defn edit-host-argv
  "cli_edit's exec: `vs edit`'s host. `edit` is the compiled program (the editor's .wasm — its debug copy
   <stem>.debug.wasm under --debug, whose names are <stem>.names — or, under --dom, Veil's page), `serve` the browser
   host's server (serve.vs compiled; --browser and --dom), `file` the edited file's absolute path, `options` the
   parsed options. The terminal: vs-term on <file>'s directory as `/` with the names for THE TRAP REPORT; --browser /
   --dom: serve.wasm on vs-aot --host with `/` preopened, <file> its --file or --project edge."
  [ctx {:keys [edit serve file options]}]
  (let [port (or (:port options) "0")
        open (if (:no-open options) [] ["--open"])
        served [(native-tool ctx "vs-aot") "--host" "--inherit-env" "--dir" "/::/" serve
                (str (:vsroot ctx) "/term/hosts/browser") edit port]
        names (str (if (str/ends-with? edit ".debug.wasm")
                     (.slice edit 0 (- (.-length edit) (.-length ".debug.wasm")))
                     (.slice edit 0 (- (.-length edit) (.-length ".wasm"))))
                   ".names")]
    (cond
      (:dom options) (into served (concat ["--project" file "--css" (str (:vsroot ctx) "/veil/src/veil/app/veil.css")] open))
      (:browser options) (into served (concat ["--file" file] open))
      :else [(native-tool ctx "vs-term") "--names" names "--dir" (str (fs/dirname file) "::/") edit (fs/basename file)])))

(defn repl-host-argv
  "launch_repl's exec: the REPL's host (repl/host.vs compiled: `host`) on vs-aot with the bridge and the terminal on,
   over the engine (repl/repl.vs compiled, or VS_REPL_ENGINE: `engine`), VS's library sources its classpath's tail."
  [ctx host engine]
  [(native-tool ctx "vs-aot") "--host" "--term" "--inherit-env" "--dir" "/::/" host (native-tool ctx "vs-aot")
   (str (:vsroot ctx) "/src") "--engine" engine])

(defn mesh-host-argv
  "cli_mesh's host run: the threads module `threads` (the mesh link's) on `workers` workers, the program's `args` after
   `--`. embed (the default) and wasmtime are the C embedder, term/hosts/c/vs-embed mesh — the wasmtime engine through
   its C library; wasmtime was the Python host vs-mesh, retired (its answers equal the embedder's: wip/ui-hosts'
   mesh receipts); node is wasm-threads/mesh.mjs."
  [ctx host threads workers args]
  (let [tail (if (seq args) (into ["--"] args) [])
        w (str workers)]
    (if (= host "node")
      (into ["node" (str (:vsroot ctx) "/wasm-threads/mesh.mjs") threads "--workers" w] tail)
      (into [(str (:vsroot ctx) "/term/hosts/c/vs-embed") "mesh" threads "--workers" w] tail))))

;; ── src, src! ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- src-verb
  "cli_src: the arguments are the program's own (scripts/src.vs parses them); `vs src!` with --eval, update-in or eval
   before any `--` — or save / --save under VS_SRC_EVAL_ON_SAVE — runs the evaluator's program (src-eval)."
  [ctx mode args]
  (let [on-save (let [v (env ctx "VS_SRC_EVAL_ON_SAVE")] (and v (not= v "0") (not= v "false")))
        eval? (and (= mode "src!")
                   (some (fn [a] (or (contains? #{"--eval" "update-in" "eval"} a)
                                     (and on-save (contains? #{"save" "--save"} a))))
                         (take-while (fn [a] (not= a "--")) args)))]
    {:do :src :verb mode :program (if eval? "src-eval" "src") :args (vec args)}))

;; ── the clj grammar (cli_clj, clj_main) ──────────────────────────────────────────────────────────────────────────────

(defn- clj-refuse [spelling row why]
  (die (str "'" spelling "' is not answered by the vs shell — parity row " row ": " why)))

(def ^:private resolver "which the vs shell does not perform — the resolver family owns it")

(def ^:private clj-opt-refusals
  "cli_clj's -S options and their parity rows."
  {"-Sdeps-file" ["P18" "not a stock clj option (a deps.clj extra); stock's route is -Sdeps with the file's contents"]
   "-Shelp" ["P19" "not a stock clj option (a deps.clj extra)"]
   "-Spom" ["P15" "removed from stock clj; its successor is -X:deps mvn-pom"]
   "-Spath" ["P12" (str "the classpath print needs dependency resolution, " resolver)]
   "-Stree" ["P10" (str "the dependency tree needs dependency resolution, " resolver)]
   "-Sforce" ["P14" (str "forces dependency resolution, " resolver)]
   "-Srepro" ["P16" "a resolution setting (the user-level deps.edn is skipped), meaningless where the shell performs no resolution"]
   "-Strace" ["P17" (str "traces dependency resolution, " resolver)]
   "-Scp" ["P11" "by design: vs computes no classpath in the clj sense — composition is namespace-driven"]})

(declare clj-script)

(defn- clj-init-files
  "clj_main's staging of the -i inits, in order: a .clj / .cljc init is the sister's (P27); a file is read where it
   is, else under the library roots (never eve's sources); else it is no such resource. nil when every one is found."
  [ctx inits]
  (some (fn [[k v]]
          (when (= k :file)
            (cond
              (or (str/ends-with? v ".clj") (str/ends-with? v ".cljc"))
              (die (str "-i " v ": a .clj init file is the sister's code (parity row P27) — refused rather than misread as vs source"))
              (fs/file? (path ctx v)) nil
              (str/starts-with? v "eve/") (die (str "-i: no such file or resource: " v))
              (some (fn [r] (fs/file? (path ctx (str r "/" v))))
                    (compose/lib-roots (compose/context (:vsroot ctx) (:pwd ctx) (:env ctx)))) nil
              :else (die (str "-i: no such file or resource: " v)))))
        inits))

(defn- clj-no-main
  "clj_main with no main-opt: stock runs the inits, then a REPL. With no init, the REPL; with -e inits only, those
   forms as one program; an -i init is refused (a REPL cannot inherit init state)."
  [ctx inits]
  (cond
    (empty? inits) (repl ctx)
    (some (fn [[k _]] (= k :file)) inits)
    (let [f (some (fn [[k v]] (when (= k :file) v)) inits)]
      (die (str "-i " f " with no main-opt would continue into a REPL in stock clj; a vs REPL session cannot inherit init state in this build — refused rather than silently dropped (give the inits a script to run with)")))
    :else {:do :clj :verb "-M -e" :inits inits}))

(defn- clj-main
  "clj_main: clojure.main's opts — init opts (-e, -i) in order, then ONE main opt (a script, `-` for stdin, -r, -m),
   then the program's arguments verbatim."
  [ctx args]
  (loop [args args inits []]
    (let [[a & more] args]
      (cond
        (nil? a) (clj-no-main ctx inits)
        (contains? #{"-e" "--eval"} a) (if (empty? more) (die "-e needs a form") (recur (rest more) (conj inits [:eval (first more)])))
        (contains? #{"-i" "--init"} a) (if (empty? more) (die "-i needs a file") (recur (rest more) (conj inits [:file (first more)])))
        (= a "--report") (if (empty? more)
                           (die "--report needs a target (a file path, stderr or none)")
                           (clj-refuse "--report" "P24" "the report mechanism is cohost's main/exec surface, not the vs shell's; the option is refused, never swallowed"))
        (contains? #{"-m" "--main"} a) (if (empty? more)
                                         (die "-m needs a namespace name")
                                         (clj-refuse (str "-m " (first more)) "P22" "a main namespace is clj code and runs through the sister — the execution family owns it (Phase 3)"))
        (contains? #{"-r" "--repl"} a)
        (cond
          (seq more) (die "program arguments after -r cannot be bound: a REPL session's *command-line-args* has no channel from the shell (the engine's argv is fixed by vs/repl/engine.py) — refused rather than dropped")
          (seq inits) (die "-e/-i inits before -r cannot be honored: a REPL session cannot inherit one-shot init state in this build — refused rather than silently dropped (run them as a script, or load them at the prompt)")
          :else (repl ctx))
        (contains? #{"-h" "--help" "-?"} a) {:exit 0 :out usage-text}
        (= a "--") (if (seq more) (clj-script ctx (first more) (vec (rest more)) inits) (clj-no-main ctx inits))
        (= a "-") (or (clj-init-files ctx inits) {:do :clj :verb "-M -" :inits inits :args (vec more)})
        (str/starts-with? a "-") (unknown-option a)
        :else (clj-script ctx a (vec more) inits)))))

(defn- clj-script
  "clj_main's script main-opt: a .vs file that exists, run with its arguments after the inits; a .clj / .cljc script
   is the sister's (P27)."
  [ctx main pargs inits]
  (cond
    (or (str/ends-with? main ".clj") (str/ends-with? main ".cljc"))
    (clj-refuse main "P27" "a .clj script is the sister's code — .clj execution from vs is the execution family's row (Phase 3); a .vs script runs today")
    (not (str/ends-with? main ".vs")) (die (str "no such program file: " main " — a clj-shaped invocation takes a .vs file"))
    (not (fs/file? (path ctx main))) (die (str "no such program file: " main))
    :else (or (clj-init-files ctx inits) {:do :clj :verb "-M" :file main :args pargs :inits inits})))

(defn- clj
  "cli_clj: clj-opts (-S*, -P, -A, -J), then one exec-opt (-M / -X / -T / absent), then clj_main."
  [ctx args]
  (loop [args args verbose false]
    (let [[a & more] args]
      (cond
        (= a "-Sdescribe") {:exit 0 :out (describe-edn ctx)}
        (= a "-Sverbose") (recur more true)
        (= a "-Sdeps") (if (empty? more)
                         (die "-Sdeps needs an EDN string")
                         (clj-refuse "-Sdeps" "P8" (str "deps data feeds dependency resolution, " resolver)))
        (= a "-Sthreads") (if (empty? more)
                            (die "-Sthreads needs a count")
                            (clj-refuse "-Sthreads" "P13" (str "a download setting for dependency resolution, " resolver)))
        (contains? clj-opt-refusals a) (let [[row why] (get clj-opt-refusals a)] (clj-refuse a row why))
        (and a (str/starts-with? a "-S")) (unknown-option a)
        (and a (str/starts-with? a "-J")) (clj-refuse a "P25" "a JVM option: no JVM stands in vs's path, and vs refuses it by name rather than swallowing it silently")
        (= a "-P") (clj-refuse "-P" "P26" (str "prepare is dependency resolution, " resolver))
        (and a (str/starts-with? a "-A")) (clj-refuse a "P34" (str "aliases are inputs to the deps basis; the vs shell performs no resolution — the resolver family owns it"))
        :else
        (let [r (cond
                  (and a (str/starts-with? a "-X")) (clj-refuse a "P31" "an exec function from a clj lib runs through the sister — the execution family owns it (Phase 3)")
                  (and a (str/starts-with? a "-T")) (clj-refuse a "P33" "tool mode is a delegation to an external clojure in stock's world; inside the vs embedding there is no external -T")
                  (and a (str/starts-with? a "-M") (not= a "-M")) (clj-refuse a "P34" "aliases on -M are inputs to the deps basis; the vs shell performs no resolution — the resolver family owns it")
                  (= a "-M") (clj-main ctx (vec more))
                  :else (clj-main ctx (vec args)))]
          (if verbose (assoc r :verbose (describe-edn ctx)) r))))))

;; ── the verb table (cli_entry) ───────────────────────────────────────────────────────────────────────────────────────

(def clj-spellings
  "The words that route to the clj grammar (cli_entry): a clj-opt or exec-opt spelling, a main-opt spelling, `--`
   and a bare `-`."
  #{"-M" "-X" "-T" "-A" "-P" "-m" "--main" "-i" "--init" "-r" "--repl" "--report" "-" "--"})

(defn- clj-word? [w]
  (or (contains? clj-spellings w)
      (some (fn [p] (str/starts-with? w p)) ["-S" "-M:" "-X:" "-T:" "-A:" "-J"])))

(defn plan
  "What `vs <argv…>` does, as data (cli_entry): {:exit n} with :out or :err for an answer the front gives itself, or
   THE WAIT's {:exit 69 :verb … :err …} for a verb whose work waits on its §5a group."
  [ctx argv]
  (let [[verb & args] argv
        args (vec args)]
    (cond
      (nil? verb) (repl ctx)
      (contains? #{"-h" "--help" "-?"} verb) {:exit 0 :out usage-text}
      (contains? #{"-V" "--version"} verb) {:exit 0 :out (str "vs " (version ctx) "\n")}
      (contains? #{"-q" "--quiet"} verb) (plan ctx args)
      (contains? #{"-e" "--eval"} verb) (eval-form args)
      (contains? #{"run" "eval" "count"} verb) (file-verb ctx verb args)
      (= verb "compile") (compile-verb ctx args)
      (= verb "detranspile") ((module-verb ctx "detranspile" detranspile-specs {:out "detranspile: -o needs a path"}
                                           "vs detranspile <module.wasm> [-o <out>] [--map | --mappings | --dsl]") args)
      (= verb "dwarf") ((module-verb ctx "dwarf" dwarf-specs {:out "dwarf: -o needs a path"
                                                             :comp-dir "dwarf: --comp-dir needs a directory"}
                                     "vs dwarf <module.wasm> [-o <out.wasm>] [--comp-dir <dir>]") args)
      (= verb "test") (test-verb ctx args)
      (= verb "mesh") (mesh-verb ctx args)
      (= verb "edit") (edit-verb ctx args)
      (= verb "inspect") (inspect-verb ctx args)
      (contains? #{"src" "src!"} verb) (src-verb ctx verb args)
      (clj-word? verb) (clj ctx argv)
      ;; the front's own children (vs.main.test): a --jobs file, a bounded windowed / core compile — the bash's
      ;; `vs-wasm-leg --compile-windowed` and its test_one subshell
      (and (= verb "--test-one") (= 5 (count args))) {:do :test-one :args args}
      (and (contains? #{"--compile-windowed" "--compile-core"} verb) (= 1 (count args)))
      {:do :compile-windowed :file (first args) :single (= verb "--compile-core")}
      (str/starts-with? verb "-") (unknown-option verb)
      (str/ends-with? verb ".vs") (file-verb ctx "run" argv)
      :else (die (str "unknown verb '" verb "' (see `vs --help`)")))))

(defn main
  "Prints the plan of `vs <argv…>` — its :out on stdout, -Sverbose's describe and its :err line on stderr — and
   answers its exit code."
  [ctx argv]
  (let [p (plan ctx (vec argv))]
    (when-let [v (:verbose p)] (binding [*out* *err*] (print v) (flush)))
    (if (:do p)
      (run/execute ctx p)
      (do (when-let [o (:out p)] (print o) (flush))
          (when-let [e (:err p)] (binding [*out* *err*] (println e) (flush)))
          (:exit p)))))
