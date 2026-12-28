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
;; verb whose work is a compile or a run (§5a groups 3 and 4: vs.main.run/execute does it). (main ctx argv) prints a plan, or executes it, and answers the exit code.
;;
;; PROGRAM ARGUMENTS. The tokens after a program's file are the program's but `-q`, `--quiet` and `--`, which the
;; bash's split_file_args drops there too (its header's PROGRAM ARGUMENTS says verbatim; the code is what runs:
;; `vs run f.vs a -- -- b` gives ("a" "b") from both, measured 2026-11-23). Before the file, `--` still ends the options
;; (the next token is the file) and `-q` is accepted and changes nothing.
;;
;; THE WORK (§5a groups 3, 4 and 5): compile (and `--print-sources`), run, `<file>.vs`, eval, -e, count, detranspile,
;; dwarf, src, src!, the clj grammar's script / stdin / -e runs and test are done by vs.main.run (vs.main.test for test)
;; on the native engine (vs.main.build: every program the bash ran under wasmtime runs as `<aot> … <module>` through
;; the vs.host bridge). Four argvs are the front's own children, never typed: `--session-records <job>` (the records of one
;; compile session of a first launch), `--test-one <file> <result> <dir>
;; <timeout> <core>` (a --jobs file) and `--compile-windowed` / `--compile-core <file>` (a bounded compile) — the
;; bash's test_one subshell and `vs-wasm-leg --compile-windowed`; through bin/vs the bash calls them unknown options.
;;
;; EXIT 69 (sysexits' EX_UNAVAILABLE): a part of a verb the front has not ported names itself and exits 69. Today that
;; is one reading, `vs detranspile --dsl` with wasm2wat on PATH (vs.main.run/detranspile). THE WAIT that once answered
;; edit, inspect and the REPL so is gone: their hosts run (R1 G15, 2026-11-30: its stub had no caller left). Every
;; exit code is listed in docs/build.md, "Exit codes", which `vs --help` names.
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
            [vs.main.clj :as clj]
            [vs.main.compose :as compose]
            [vs.main.fs :as fs]
            [vs.main.help :as help]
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
  ["HOME" "PATH" "CLJ_CONFIG" "CLJ_CACHE" "GITLIBS" "XDG_CONFIG_HOME" "XDG_CACHE_HOME" "WASMTIME_BIN" "VALUESCRIPT_PATH" "VALUESCRIPT_CORE_PATH"
   "VS_TEST_DIR" "VS_TEST_JOBS" "VS_TEST_LEGS" "VS_TEST_RECEIPT" "VS_SRC_EVAL_ON_SAVE"
   "VS_SOURCE_DIR" "VS_CLJ_ROOTS" "VS_CLJS_ROOTS" "VS_LIB_ROOTS" "VS_GIT_ROOTS" "VS_HOST_ROOTS" "VS_EVE_ROOT" "VS_REPL_PATH"
   "VS_PROGRAM_COPY" "VS_PROGRAM_SOURCE" "VS_RUN_COPY" "VS_EVE_STREAM_USE" "LIB_CHAIN_SKIP"
   ;; read by run.vs, build.vs and test.vs and missing here until 2026-12-09, so the front never saw them: VS_RUN_KEEP
   ;; (the pack's harvest of a run's threads module: the linux pack of 8ace7a8b292 carried 0 objects and a fresh
   ;; install's `vs <file>` compiled the whole system), VS_RUN_SESSION, VS_RELEASE_DELTAS, VS_TEST_COMPILE_TIMEOUT
   "VS_RUN_KEEP" "VS_RUN_SESSION" "VS_RELEASE_DELTAS" "VS_TEST_COMPILE_TIMEOUT"
   ;; THE RUN'S LAUNCH: the record the launcher looked for (aot/vs.c run_fast), where vs.main.run launch-file writes it
   "VS_RUN_LAUNCH_AT"
   ;; groups 3 and 4: the compile and the run
   "TMPDIR" "VS_AOT" "VS_HOME" "VS_COMPILE_CACHE" "VS_COMPILE_VALIDATE" "VS_COMPILE_WINDOW_BYTES"
   "VS_COMPILE_WINDOW_SLICE" "VS_COMPILE_JOBS" "VS_LINK_CORE" "VS_SOURCEMAP" "VS_SOURCEMAP_FILE" "VS_SOURCEMAP_SOURCE"
   "VS_UNRESOLVED" "VS_REPL" "VS_CORE_MODULES_CACHE" "VS_JAVA_SRC" "VS_JAVA_ROOTS" "VS_JAVA_QUOTED" "VS_SRC_CACHE"
   "VS_SRC_INDEX_BUDGET" "VS_SRC_INDEX_JOBS" "VS_UNI_FRAME" "VS_ROW_TRACE" "VS_F1" "VS_F3a" "VS_F3b" "VS_F3c" "VS_F3d"
   "VS_F3e" "VS_F3f" "VS_F3h" "VS_F3r" "VS_F3j" "VS_RUNG" "VS_F2" "VS_F4" "VS_F5" "VS_F5_TRACE" "VS_F5_SPLICE"
   "VS_TUPLE" "VS_STAB_VEC" "VS_LINEVIEW" "VS_F6" "VS_F6_FWD" "VS_F6_LINES" "VS_ROW" "VS_BYTEROW"
   ;; lever T1's switch (jit_wasm.vs w5-f3-read-mask bit 2048), forwarded by build.vs guest-env-args: unread here, the
   ;; front never saw it and the compile ran without T1 (MEASURED 2026-12-03, pair 08eb915035051988: byte-equal modules)
   "VS_T1"
   ;; the cap on the run's threads (vs.main.run/run-workers) and VS_WORKERS, read only to be refused (it is gone,
   ;; 2026-11-30); THE MESH LINK's switch (the cache key)
   "VS_MAX_THREADS" "VS_WORKERS" "VS_INLINING" "VS_LINK_MESH" "VS_LIB_STREAM" "VS_LIB_STREAM_MIN"
   ;; THE MACRO ROUTE (compile-session, BUILD-CUTOVER §5 C4): the session's image, its route switches, its embedder, its
   ;; scratch kept or its dump moved
   "VS_CLI_SESSION_IMAGE" "VS_RUN_CORE" "VS_CLI_COMPILE" "VS_CLI_HOST" "VS_EVE_STREAM_SESSION" "VS_EMBED" "VS_SESSION_KEEP"
   "VS_SESSION_DUMP_TO" "VS_SESSION_DUMP_MAP"
   ;; THE PROGRAM'S CLOSURE stream's opt-out (eve-stream-decide), and compose's stage times on stderr
   "VS_EVE_CLOSURE_STREAM" "VS_COMPOSE_TRACE"
   ;; THE DEFAULT CORE's opt-out (vs.main.compose/core-surface-on?: VS_CORE=vs keeps a program on VS's own core)
   "VS_CORE"
   ;; THE SEAT's opt-out (vs.main.seat/with-seat). MEASURED absent before (2026-12-25 8:34 AM ET): `VS_SEAT=0 vs run` of
   ;; usermanager-example built the seat all the same, and fetched for it
   "VS_SEAT"
   ;; THE RUN ENGINE (vs.main.build/run-engine, program-argv, interp): the tier, the promotion threshold, the
   ;; interpreter. MEASURED absent before (2026-11-24 11:00 AM ET): `VS_RUN_ENGINE=native vs run` ran vs-interp
   ;; (strace: the run's execve), the switch read by build.vs never reaching the front
   "VS_RUN_ENGINE" "VS_PROMOTE" "VS_INTERP"
   ;; group 5: the test runner
   "VS_FRONT" "VS_TEST_TIMEOUT" "VS_TEST_UP1_CMD" "VS_TEST_UP1_RECEIPT" "VS_TEST_EVAL_PARITY_CMD" "VS_REPL_ENGINE" "VS_BIN"
   ;; five the front read and this list did not carry, so they never reached it. MEASURED (2026-12-02 12:55 AM ET,
   ;; 0e7d1e1c37): `VS_INSPECT_BROKER=<a file there> vs inspect --no-open` answered "the atom broker's program is absent
   ;; — set VS_INSPECT_BROKER" (and so the engine pack's inspect warm-up compiled nothing: five GAP lines in every pack
   ;; log, Actions run 46803357166); VS_RUN_CACHE=0 and VS_MESH_RUN_CACHE=0 turned off the launcher's caches and not
   ;; this front's
   "VS_RUN_CACHE" "VS_MESH_RUN_CACHE" "VS_INSPECT_BROKER" "VS_SOURCEMAP_CONTENT" "WASMTIME_C_API"
   ;; a page build's source map (build.vs attach-sourcemap, docs/sourcemap.md §"A page build in DevTools"). MEASURED
   ;; absent before (2026-12-05): VS_SOURCEMAP_EMBED=1 VS_SOURCEMAP_HYDRATE=1 `vs compile` attached the plain map
   "VS_SOURCEMAP_EMBED" "VS_SOURCEMAP_HYDRATE" "VS_SOURCEMAP_HYDRATE_WINDOW" "VS_SOURCEMAP_RECORDS"
   ;; THE RECORDS RELEASE (vs.main.run release-store, hydrate-run): the store's place and the pull's opt-out, which bin/vs's
   ;; bash honoured until the verbs moved here (2026-12-08). Read from the context, so unread until listed: MEASURED absent
   ;; (2026-12-08, read from front.vs:25) — VS_RELEASE_STORE and VS_RELEASE_PULL=0 were silently ignored
   "VS_RELEASE_STORE" "VS_RELEASE_PULL"
   ;; the heavy-job lock a release cut takes around each of its processes (vs.main.compose/heavy-lock). MEASURED absent
   ;; before (2026-12-13, 3:27 PM ET): VS_HEAVY_LOCK=<a held file> bin/vs release cut --each ran cut-plan at once —
   ;; the variable was read from the context and never reached it
   "VS_HEAVY_LOCK"])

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

(def usage-text "`vs --help` (vs.main.help: the one source of every help text the front prints)" help/usage-text)

(def test-usage-text "`vs test --help`: vs-wasm-leg test_usage, byte for byte" help/test-usage-text)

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
  "`vs -Sdescribe`: the script's own keys for the options `o` (vs.main.clj/describe-text), then the vs runtime's facts;
   printed without booting anything."
  [ctx o]
  (let [art (artifact ctx) v (:vsroot ctx)]
    (str (clj/describe-text ctx o) "\n"
         " :artifact " (edn-str art) "\n :artifact-present " (if (fs/file? (path ctx art)) "true" "false") "\n"
         " :core " (edn-str (core-path ctx)) "\n :wasmtime " (edn-str (or (command-v ctx (or (env ctx "WASMTIME_BIN") "wasmtime")) "absent")) "\n"
         " :sister :unloaded\n :repl " (edn-str (str v "/src/repl/vs-repl")) "}\n")))

;; ── answers ──────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- die
  "bash die: `vs: <msg>` on stderr, exit `code` (2 when none is given)."
  ([msg] (die msg 2))
  ([msg code] {:exit code :err (str "vs: " msg)}))

(defn- unknown-option [o] (die (str "unknown option '" o "' (see `vs --help`)")))

(defn help-block
  "The block of a usage text whose first line starts with `head` (`  vs build `): that line and the indented lines under
   it, up to the next `  vs ` line; \"\" when no line does."
  [text head]
  (let [ls (drop-while (fn [l] (not (str/starts-with? l head))) (str/split-lines text))]
    (if (empty? ls)
      ""
      (str (str/join "\n" (cons (first ls) (take-while (fn [l] (and (not (str/starts-with? l "  vs ")) (str/starts-with? l " "))) (rest ls))))
           "\n"))))

(defn- repl
  "launch_repl: the REPL's host (src/repl/host.vs) and engine (src/repl/repl.vs)."
  [_ctx]
  {:do :repl :verb "repl"})

;; ── options through vs.cli ───────────────────────────────────────────────────────────────────────────────────────────

(def ^:private quiet-spec ["-q" "--quiet" "accepted; changes nothing"])

;; THE OVERFLOW MODE (type-system unit N; docs/type-system/UN-one-number-system.md §2.4a; PLAN §3a, John 2026-12-11:
;; "Let's make this a compile time flag option"): what `+ - * inc dec` and unary minus do past the long range in the
;; program being compiled — wrap (the default, the wasm instruction's answer) or throw ArithmeticException "long
;; overflow" (JVM Clojure's). A compile option of run, eval, -e, compile, test and bench; never an environment
;; variable. The parsed word travels in the plan as :long-overflow, only when it was given, and vs.main.run hands
;; "throw" to the compile (build.vs: the directive form first in the composed text, and every key).
(def ^:private overflow-spec [nil "--long-overflow MODE" "+ - * inc dec past the long range: wrap (the default) or throw"])

(defn- overflow-refusal
  "nil for no mode, `wrap` or `throw`; else the answer that refuses the word"
  [verb m]
  (when (and (some? m) (not (contains? #{"wrap" "throw"} m)))
    (die (str verb ": --long-overflow is wrap or throw, not '" m "'"))))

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

(def ^:private workers-gone
  "`--workers` and VS_WORKERS are gone (operator 2026-11-30: \"--workers doesn't make sense. In Clojure/Java we don't
   specify thread count; it's implied. We might allow a max thread limit, which is different.\"): every run takes a
   thread a core, and --max-threads N / VS_MAX_THREADS caps them."
  "is gone: a run takes a thread a core; cap the threads with --max-threads N (or VS_MAX_THREADS=N)")

(defn- split-file-args
  "split_file_args: [answer nil] or [nil {:file f :args program-args :max-threads m}] — options (-q, and for `run` and
   `eval` `--max-threads N`, the cap on the run's threads) up to the file, `--` making the next token the file, then
   every token after the file the program's but -q / --quiet and `--` (the bash drops them there too). An empty token is
   no file. `--workers` before the file is refused, naming --max-threads (workers-gone)."
  [mode args]
  ;; mnext: nil, or the option whose value the next token is (:max-threads, :long-overflow); ov: the overflow mode
  (loop [as (seq args) file nil pargs [] dd false mnext nil mx nil ov nil]
    (if (empty? as)
      (cond
        (= mnext :max-threads) [(die (str mode ": --max-threads needs a count")) nil]
        (= mnext :long-overflow) [(die (str mode ": --long-overflow needs a mode (wrap or throw)")) nil]
        (and (= mode "count") (seq pargs)) [(die "`vs count` takes one program file and no program arguments") nil]
        :else [nil (cond-> {:file file :args pargs :max-threads mx} ov (assoc :long-overflow ov))])
      (let [a (first as) r (rest as) set (fn [x] (when-not (= x "") x))]
        (cond
          (= mnext :max-threads) (recur r file pargs dd nil a ov)
          (= mnext :long-overflow) (recur r file pargs dd nil mx a)
          file (recur r file (if (contains? #{"-q" "--quiet" "--"} a) pargs (conj pargs a)) dd nil mx ov)
          dd (recur r (set a) pargs dd nil mx ov)
          (= a "--") (recur r file pargs true nil mx ov)
          (contains? #{"-q" "--quiet"} a) (recur r file pargs dd nil mx ov)
          (and (contains? #{"run" "eval"} mode) (= a "--max-threads")) (recur r file pargs dd :max-threads mx ov)
          ;; `vs run --long-overflow throw <file.vs>` (overflow-spec): before the file, as --max-threads is
          (and (contains? #{"run" "eval"} mode) (= a "--long-overflow")) (recur r file pargs dd :long-overflow mx ov)
          (and (contains? #{"run" "eval"} mode) (or (= a "--workers") (str/starts-with? a "--workers=")))
          [(die (str mode ": --workers " workers-gone)) nil]
          (str/starts-with? a "-") [(unknown-option a) nil]
          :else (recur r (set a) pargs dd nil mx ov))))))

(defn- file-verb
  "cli_file_verb: `vs run|eval|count <file.vs> [args…]` (and `vs <file.vs> …`); for `run` and `eval`, the cap on the
   threads checked (--max-threads, else VS_MAX_THREADS: digits, at least 1) — the run's count itself is vs.main.run's,
   a thread a core under the cap. VS_WORKERS is refused (workers-gone)."
  [ctx mode args]
  (let [[a r] (split-file-args mode args)
        run? (contains? #{"run" "eval"} mode)
        m (:max-threads r)
        em (env ctx "VS_MAX_THREADS")]
    (cond
      a a
      (and run? (env ctx "VS_WORKERS")) (die (str "VS_WORKERS " workers-gone))
      (nil? (:file r)) (die (str mode ": no program file (`vs " mode " <file.vs>`)"))
      (not (fs/file? (path ctx (:file r))))
      (die (if (str/ends-with? (:file r) ".vs")
             (str "no such program file: " (:file r))
             (str "no such program file: " (:file r) " — `vs " mode "` takes a .vs file")))
      (and m (or (not (digits? m)) (= 0 (parse-long m)))) (die (str mode ": --max-threads is a count >= 1, not '" m "'"))
      (overflow-refusal mode (:long-overflow r)) (overflow-refusal mode (:long-overflow r))
      (and run? (nil? m) em (or (not (digits? em)) (= 0 (parse-long em))))
      (die (str "VS_MAX_THREADS is a count >= 1, not '" em "'"))
      :else (merge {:do (keyword mode) :verb mode} (dissoc r :max-threads) (when run? {:max-threads m})))))

;; ── -e (cli_eval_form) ───────────────────────────────────────────────────────────────────────────────────────────────

(defn- eval-form
  "cli_eval_form: `vs -e '<form>' [-q] [-- args…]` — the form, then -q, then `--` and the program's arguments."
  [ctx args]
  (if (empty? args)
    (die "-e needs a form (`vs -e '(+ 1 2)'`)")
    (let [[form & more] args
          [opts tail] (split-with (fn [x] (not= x "--")) more)
          ;; `vs -e '<form>' --long-overflow throw` (overflow-spec): aot/vs.c's THE -e ENTRY serves no line with a word
          ;; after the form but -q (eval_slot), so the launcher never answers this line from a default-mode entry
          [a r] (parse (vec opts) [quiet-spec overflow-spec] {:long-overflow "-e: --long-overflow needs a mode (wrap or throw)"})
          ov (:long-overflow (:options r))]
      (cond
        ;; clojure.main's own line: more init opts, a main opt or a script after the form
        (and (seq opts) (or (contains? #{"-e" "--eval" "-i" "--init" "-m" "--main" "-r" "--repl" "--report" "-"} (first opts))
                            (fs/file? (path ctx (first opts))))) nil
        a a
        (seq (:arguments r)) (die "-e takes one form and no program arguments (program arguments follow `--`)")
        (overflow-refusal "-e" ov) (overflow-refusal "-e" ov)
        :else (cond-> {:do :eval-form :verb "-e" :form form :args (vec (rest tail))} ov (assoc :long-overflow ov))))))

;; ── compile ──────────────────────────────────────────────────────────────────────────────────────────────────────────

(def compile-specs
  "`vs compile <file.vs> [-o | --out <out.wasm>] [--aot] [--sourcemap] [--debug] [--validate] [--repl | --no-repl]
   [--long-overflow wrap|throw]`"
  [["-o" "--out PATH" "the output module (default <stem>.wasm beside the source)"]
   [nil "--aot" "also precompile the module into <out>.cwasm"]
   [nil "--sourcemap" "embed the source's text in the module's source map"]
   [nil "--debug" "attach the program's names as a name section"]
   [nil "--validate" "have wasmtime validate the linked module (the default)"]
   [nil "--repl" "carry the REPL (THE REPL MODE)"]
   [nil "--no-repl" "compile the source static"]
   [nil "--print-sources" "print every source the compile composes, the file last, and compile nothing"]
   overflow-spec
   quiet-spec])

(defn- compile-verb
  "cli_compile's argv: the options anywhere, then one program file."
  [ctx args]
  (let [[a r] (parse args compile-specs {:out "compile: -o needs a path"
                                         :long-overflow "compile: --long-overflow needs a mode (wrap or throw)"})]
    (cond
      a a
      (overflow-refusal "compile" (:long-overflow (:options r))) (overflow-refusal "compile" (:long-overflow (:options r)))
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
   overflow-spec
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
      (and e (str/includes? e "--long-overflow")) (die "test: --long-overflow needs a mode (wrap or throw)")
      e (let [opt (re-find #"-j|--jobs" e)] (die (str "test: " opt " needs a number (`vs test --jobs N`)")))
      (:help o) {:exit 0 :out test-usage-text}
      (overflow-refusal "test" (:long-overflow o)) (overflow-refusal "test" (:long-overflow o))
      ;; the receipt is the default mode's suite: a throw run is read from its summary line, never banked
      (and (:rebank o) (= "throw" (:long-overflow o))) (die "test: --rebank banks the default mode's suite — not with --long-overflow throw")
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

;; ── edit, inspect ──────────────────────────────────────────────────────────────────────────────────────────────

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
      :else {:do :edit :verb "edit" :file (first files) :options (:options r)})))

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
      :else {:do :inspect :verb "inspect" :options (assoc (:options r) :port port)})))

;; ── THE UI HOSTS (BUILD-CUTOVER §5a group 6): what edit, the REPL and a run's workers launch, natively ──────────────────────────
;; Each function answers the argv of the host process a verb execs once its programs are compiled (§5a group 3) — the
;; native hosts, no python3: the terminal host src/engine/aot/out/vs-term (vs-load --term), the browser
;; host's server src/term/hosts/browser/serve.vs and the REPL's host src/repl/host.vs, each run by the native launcher vs-aot
;; with the vs.host bridge on, and the mesh's C embedder. Edit and the REPL run through these; every program run's workers are vs.main.run/mesh-run's. Measured against the Python hosts they replace: the commits of wip/ui-hosts, e543c274c3 on.

(defn native-tool
  "<vsroot>/src/engine/aot/out/<name>: the native tools aot/build.c builds (vs-aot, vs-load, vs-term)."
  [ctx name]
  (str (:vsroot ctx) "/src/engine/aot/out/" name))

(defn edit-host-argv
  "cli_edit's exec: `vs edit`'s host (vs.main.run/edit-host-argv)."
  [ctx m]
  (run/edit-host-argv ctx m))

(defn repl-host-argv
  "launch_repl's exec: the REPL's host (vs.main.run/repl-host-argv)."
  [ctx host engine]
  (run/repl-host-argv ctx host engine))

(defn mesh-host-argv
  "cli_mesh's host run: the threads module `threads` (the mesh link's) on `workers` workers, the program's `args` after
   `--` — vs.main.run/mesh-host-argv, every multi-threaded run's (§5a group 6)."
  [ctx host threads workers args]
  (run/mesh-host-argv ctx host threads workers args))

;; ── src, src! ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- src-verb
  "cli_src: the arguments are the program's own (scripts/src.vs parses them); `vs src!` with --eval, update-in or eval
   before any `--` — or save / --save under VS_SRC_EVAL_ON_SAVE — runs the evaluator's program (src-eval)."
  [ctx mode args]
  (if (or (empty? args) (contains? #{"-h" "--help" "-?"} (first args)))
    ;; the src program's own answer (vs.src-cmd/run: no arguments, or a help word first), given here from the same
    ;; text (vs.main.help) without compiling the program (R1 G5: it compiled for over 60 s first)
    {:exit 0 :out (str (str/join "\n" help/src-help-lines) "\n")}
  (let [on-save (let [v (env ctx "VS_SRC_EVAL_ON_SAVE")] (and v (not= v "0") (not= v "false")))
        eval? (and (= mode "src!")
                   (some (fn [a] (or (contains? #{"--eval" "update-in" "eval"} a)
                                     (and on-save (contains? #{"save" "--save"} a))))
                         (take-while (fn [a] (not= a "--")) args)))]
    {:do :src :verb mode :program (if eval? "src-eval" "src") :args (vec args)})))

;; ── the clj grammar (cli_clj, clj_main) ──────────────────────────────────────────────────────────────────────────────

(declare clj-script)

(defn- clj-thrown
  "clojure.main's answer to arguments it throws on before a program runs: the error's class and message, reported as a
   run's own error is (vs.main.run)"
  [class message]
  {:do :thrown :verb "-M" :class class :message message})

(defn- no-such-file [f] (clj-thrown 'java.io.FileNotFoundException (str f " (No such file or directory)")))

(defn- clj-file
  "the file clojure.main reads for the script or -i argument `v`: `@/x` and `@x` name a class path resource, any other a
   path, here also a resource under the library roots (never eve's sources); nil when there is none"
  [ctx v]
  (let [at? (str/starts-with? v "@")
        v (if at? (subs v (if (str/starts-with? v "@/") 2 1)) v)]
    (if (and (not at?) (fs/file? (path ctx v)))
      v
      (when-not (str/starts-with? v "eve/")
        (some (fn [r] (let [p (str r "/" v)] (when (fs/file? (path ctx p)) p)))
              (compose/lib-roots (compose/context (:vsroot ctx) (:pwd ctx) (:env ctx))))))))

(defn- clj-init-files
  "the error of the first -i file that is not there, or nil when every one is found"
  [ctx inits]
  (some (fn [[k v]] (when (and (= k :file) (nil? (clj-file ctx v))) (no-such-file v))) inits))

(defn- clj-no-main
  "clj_main with no main-opt: with no init, the REPL; with inits, clojure.main's null-opt runs them and ends (no REPL).
   MEASURED before (2026-12-24): `-M -i f.clj` was refused, under the claim that stock goes on to a REPL"
  [ctx inits]
  (cond
    (empty? inits) (repl ctx)
    (some (fn [[k _]] (= k :file)) inits) (or (clj-init-files ctx inits) {:do :clj :verb "-M -i" :inits inits :args []})
    :else {:do :clj :verb "-M -e" :inits inits}))

(defn- report-flag
  "the target of the last --report among clojure.main's init opts, or nil"
  [args]
  (loop [[a v & more] args t nil]
    (cond (= a "--report") (recur more v)
          (contains? #{"-e" "--eval" "-i" "--init"} a) (recur more t)
          :else t)))

(declare clj-main-plan)

(defn- clj-main
  "clojure.main's arguments as a plan (clj-main-plan), with where its error report goes (--report) when they say"
  [ctx args]
  (let [q (clj-main-plan ctx args) t (report-flag args)]
    (cond-> q (and t (:do q)) (assoc :report t))))

(defn- clj-main-plan
  "clj_main: clojure.main's opts — init opts (-e, -i) in order, then ONE main opt (a script, `-` for stdin, -r, -m),
   then the program's arguments verbatim."
  [ctx args]
  (loop [args args inits []]
    (let [[a & more] args]
      (cond
        (nil? a) (clj-no-main ctx inits)
        (contains? #{"-e" "--eval"} a) (if (empty? more) (clj-thrown 'java.lang.NullPointerException "Cannot invoke \"String.length()\" because \"s\" is null") (recur (rest more) (conj inits [:eval (first more)])))
        (contains? #{"-i" "--init"} a) (if (empty? more) (clj-thrown 'java.lang.NullPointerException nil) (recur (rest more) (conj inits [:file (first more)])))
        (= a "--report") (if (empty? more)
                           (die "--report needs a target (a file path, stderr or none)")
                           (recur (rest more) inits))
        (contains? #{"-m" "--main"} a) (if (empty? more)
                                         (clj-thrown 'java.lang.IllegalArgumentException "no conversion to symbol")
                                         (or (clj-init-files ctx inits)
                                             {:do :clj :verb "-m" :main-ns (first more) :args (vec (rest more)) :inits inits}))
        (contains? #{"-r" "--repl"} a)
        (or (clj-init-files ctx inits) (cond-> (repl ctx) (seq inits) (assoc :inits inits) (seq more) (assoc :args (vec more))))
        (contains? #{"-h" "--help" "-?"} a) {:exit 0 :out (str (str/join "\n" help/clojure-main-lines) "\n")}
        (= a "--") (if (seq more) (clj-script ctx (first more) (vec (rest more)) inits) (clj-no-main ctx inits))
        (= a "-") (or (clj-init-files ctx inits) {:do :clj :verb "-M -" :inits inits :args (vec more)})
        :else (clj-script ctx a (vec more) inits)))))

(defn- clj-script
  "clj_main's script main-opt: a file that exists (.clj, .cljc, .vs, or any name, as clojure.main loads it), run with
   its arguments after the inits."
  [ctx main pargs inits]
  (if-let [f (clj-file ctx main)]
    (or (clj-init-files ctx inits) {:do :clj :verb "-M" :file f :args pargs :inits inits})
    (no-such-file main)))

(defn- clj-verb
  "the Clojure CLI's command line (vs.main.clj/parse, the script's own option loop): an answer; clojure.main's arguments
   with no class path asked for, planned here; else a run over the class path (vs.main.run/clojure-run). Of the
   `-J` options, a -Dname=value is the run's Java property (vs.main.clj/java-props); any other sets a JVM, and nothing here."
  [ctx args]
  (let [o (clj/parse args)
        plain? (and (not-any? o [:sdeps :scp :path :tree :trace :prep :pom :aliases :tool-name])
                    (contains? #{:main :repl} (:mode o)) (= "" (:repl-aliases o))
                    (not (fs/file? (path ctx "deps.edn"))))]
    (cond
      (:exit o) o
      (:help o) {:exit 0 :out usage-text}
      (:describe o) {:exit 0 :out (str (when (:verbose o) (clj/verbose-text ctx o)) (describe-edn ctx o))}
      :else (cond-> (if (and plain? (not-any? (fn [a] (or (= a "-m") (= a "--main"))) (:args o)))
                      (let [q (clj-main ctx (:args o)) ps (clj/java-props o nil)]
                        (cond-> q
                          (and (:do q) (not= ps "")) (assoc :java-props ps)
                          (and (= :repl (:mode o)) (seq (:args o))) (assoc :warn (clj/implicit-main-warning o))))
                      {:do :clojure :verb "clojure" :o o :plan clj-main})
              (:verbose o) (assoc :verbose (clj/verbose-text ctx o))))))

;; ── the verb table (cli_entry) ───────────────────────────────────────────────────────────────────────────────────────

(def clj-spellings
  "The whole words that route to the clj grammar (cli_entry), beside its prefixes (clj-word?): a main-opt spelling, `--`
   and a bare `-`."
  #{"-version" "-P" "-m" "--main" "-i" "--init" "-r" "--repl" "--report" "-" "--"})

(defn- clj-word? [w]
  (or (contains? clj-spellings w)
      (some (fn [p] (str/starts-with? w p)) ["-S" "-M" "-X" "-T" "-A" "-J" "-R" "-C" "-O"])))

(defn plan
  "What `vs <argv…>` does, as data (cli_entry): {:exit n} with :out or :err for an answer the front gives itself, or
   {:do …} for the work vs.main.run/execute does."
  [ctx argv]
  (let [[verb & args] argv
        args (vec args)]
    (cond
      (nil? verb) (repl ctx)
      (contains? #{"-h" "--help" "-?"} verb) {:exit 0 :out usage-text}
      (contains? #{"-V" "--version"} verb) {:exit 0 :out (str "vs " (version ctx) "\n")}
      (contains? #{"-q" "--quiet"} verb) (plan ctx args)
      (contains? #{"-e" "--eval"} verb) (or (eval-form ctx args) (clj-verb ctx argv))
      (contains? #{"run" "eval" "count"} verb) (file-verb ctx verb args)
      (= verb "compile") (compile-verb ctx args)
      (= verb "detranspile") ((module-verb ctx "detranspile" detranspile-specs {:out "detranspile: -o needs a path"}
                                           "vs detranspile <module.wasm> [-o <out>] [--map | --mappings | --dsl]") args)
      (= verb "dwarf") ((module-verb ctx "dwarf" dwarf-specs {:out "dwarf: -o needs a path"
                                                             :comp-dir "dwarf: --comp-dir needs a directory"}
                                     "vs dwarf <module.wasm> [-o <out.wasm>] [--comp-dir <dir>]") args)
      (= verb "test") (test-verb ctx args)
      (= verb "edit") (edit-verb ctx args)
      (= verb "inspect") (inspect-verb ctx args)
      ;; `vs build --help`: the build block of `vs --help` and vs-build.vs's usage, both from vs.main.help, without
      ;; compiling the build (R1 G5: it compiled toolchain/vs-build.vs for over 60 s first)
      (= verb "build") (if (some (fn [a] (contains? #{"-h" "--help" "-?"} a)) args)
                         {:exit 0 :out (str (help-block usage-text "  vs build ") help/build-usage "\n")}
                         {:do :build :verb "build" :args args})
      ;; no mesh verb (operator 2026-11-27, 2026-11-30 "fix it"): every run is multi-threaded
      (= verb "mesh") (die "there is no `vs mesh`: every `vs run` is multi-threaded, a thread a core — run it with `vs run <file.vs>` (see `vs --help`)")
      (= verb "dist") {:do :dist :verb "dist" :args args}
      ;; THE PERF TABLE (vs.main.run bench-run): `vs bench --help` answers from the usage text, compiling nothing
      ;; `vs bench --long-overflow throw`: the board hands the mode to each `vs run` of its rows; the word is checked
      ;; here, before the board compiles
      (= verb "bench") (let [bad (some (fn [[a m]] (when (= a "--long-overflow") (overflow-refusal "bench" (or m ""))))
                                       (map vector args (concat (rest args) [nil])))]
                         (cond
                           (some (fn [a] (contains? #{"-h" "--help" "-?"} a)) args)
                           {:exit 0 :out (help-block usage-text "  vs bench ")}
                           bad bad
                           :else {:do :bench :verb "bench" :args args}))
      ;; VsM's theorems (vs.main.run prove-run, recheck-run; docs/type-system/U6-vsm-model.md §2.5, §2.7): `prove` checks
      ;; them with the .vs kernel, `recheck` hands the same terms to Lean 4's kernel, the one foreign step
      (= verb "prove") (if (some (fn [a] (contains? #{"-h" "--help" "-?"} a)) args)
                         {:exit 0 :out (help-block usage-text "  vs prove")}
                         {:do :prove :verb "prove" :args args})
      (= verb "recheck") (if (some (fn [a] (contains? #{"-h" "--help" "-?"} a)) args)
                           {:exit 0 :out (help-block usage-text "  vs recheck ")}
                           {:do :recheck :verb "recheck" :args args})
      ;; the records release (vs.main.run release-run, hydrate-run): bin/vs's bash until 2026-12-08
      (= verb "release") {:do :release :verb "release" :args args}
      (= verb "hydrate") {:do :hydrate :verb "hydrate"}
      ;; `vs upgrade` is the launcher's (vs.c upgrade): it replaces the engine this front runs on
      (= verb "upgrade") (die "`vs upgrade` runs through bin/vs (the launcher replaces the engine; this front cannot)")
      (contains? #{"src" "src!"} verb) (src-verb ctx verb args)
      (clj-word? verb) (clj-verb ctx argv)
      ;; cohost's command line, `cohost :<target> <clojure arguments>`: this program is the target :vs; another target's
      ;; is the program that runs it, `clojure` for :clj and :jvm, `cohost` for the rest
      (= verb ":vs") (plan ctx args)
      (str/starts-with? verb ":") {:do :target :verb verb :prog (if (contains? #{":clj" ":jvm"} verb) "clojure" "cohost")
                                   :args (if (contains? #{":clj" ":jvm"} verb) args (vec argv))}
      ;; the front's own children (vs.main.test): a --jobs file, a bounded windowed / core compile — the bash's
      ;; `vs-wasm-leg --compile-windowed` and its test_one subshell
      ;; a sixth word of --test-one and a second of the compile children is the overflow mode of the parent's run
      ;; (`throw`; absent for the default): the mode is a word of the command line here too, never the environment
      (and (= verb "--session-records") (= 1 (count args))) {:do :session-records :file (first args)}
      (and (= verb "--test-one") (contains? #{5 6} (count args))) {:do :test-one :args args}
      (and (contains? #{"--compile-windowed" "--compile-core"} verb) (contains? #{1 2} (count args)))
      (cond-> {:do :compile-windowed :file (first args) :single (= verb "--compile-core")}
        (= "throw" (second args)) (assoc :long-overflow "throw"))
      (str/starts-with? verb "-") (unknown-option verb)
      (str/ends-with? verb ".vs") (file-verb ctx "run" argv)
      ;; `clojure script.clj args…`: clojure.main's script path
      (or (str/ends-with? verb ".clj") (str/ends-with? verb ".cljc")) (clj-verb ctx argv)
      :else (die (str "unknown verb '" verb "' (see `vs --help`)")))))

(defn main
  "Prints the plan of `vs <argv…>` — -Sverbose's lines and its :out on stdout, its :warn and :err lines on stderr — and
   answers its exit code."
  [ctx argv]
  (let [p (plan ctx (vec argv))]
    (when-let [v (:verbose p)] (print v) (flush))
    (when-let [w (:warn p)] (binding [*out* *err*] (println w) (flush)))
    (if (:do p)
      ;; :env-names — the variables this front reads — for what a run keeps for the launcher (vs.main.run's THE REPL
      ;; ENTRY names each one's value, an unset one empty)
      (run/execute (assoc ctx :env-names env-names) p)
      (do (when-let [o (:out p)] (print o) (flush))
          (when-let [e (:err p)] (binding [*out* *err*] (println e) (flush)))
          (:exit p)))))
