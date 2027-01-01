;; test.vs — the test runner (ns vs.main.test), BUILD-CUTOVER §5a group 5: scripts/vs-wasm-leg's test_mode, test_one,
;; test_leg, test_rebank, test_kernel_modules and symbolize, ported; `vs test` runs on the native engine.
;;
;; THE TEST CONTRACT is the bash's (scripts/vs-wasm-leg --help, `vs test --help`): every *.vs and *.cljs under the
;; suite's directory but the fixtures, filtered by the patterns, each compiled in a scratch copy and its linked module
;; run, each step bounded; a verdict line a file (PASS, FAIL, WALLED with its reason), `VS-TEST: files=… pass=… fail=…
;; walled=…`, the legs for the default suite, and --rebank's receipt. The verdict lines, the summary and the receipt are
;; the bash's bytes.
;;
;; THE ENGINE. A compile runs as `compile` does here (vs.main.build); the linked program runs on the native engine:
;; `<aot> --dir <PWD>::/ <module>` (vs-aot builds the module's native object on its first run, inside the run's bound,
;; and runs it) — where the bash runs `wasmtime run`. A bound is the host's `timeout <s>` around the process (exit 124,
;; as the bash's); a compile that the bash ran in a second process of itself (`bash $0 --compile-windowed`) runs in a
;; second process of the front (`<aot> --host … <front.wasm> --compile-windowed`, the front's module named by VS_FRONT,
;; else <vsroot>/src/vs/main/front.wasm), so one bound holds the windows and the link together; --jobs N runs N files
;; at a time, each in a process of the front (`--test-one`), as the bash runs each in a subshell.
;;
;; Host programs kept, each a genuine one: <aot> (the engine), `timeout` (a process's bound: a signal after a time),
;; `git` (git coordinates; the receipt's commit), `bash` for the legs' own harness scripts (test/up1-conformance/run,
;; test/eval-parity/run) and scripts/kernel-module-build (a suite outside the tree that requires a standalone kernel
;; module). Everything else the bash spawned is VS: find, sort, grep -E (the patterns read as the VS regex dialect:
;; POSIX ERE's common subset), sed, awk (symbolize), sha256sum, python3's json.dump of the receipt, `date` in ET.

(ns vs.main.test
  "The `vs` front's test runner, in ValueScript: test_mode, test_one, test_leg, test_rebank and test_kernel_modules,
   run on the native engine through the vs.host bridge (BUILD-CUTOVER §5a group 5)."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.build :as b]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]))

(defn- env [ctx k] (c/env ctx k))

(defn- strip-nl
  "bash `$(…)`: the text without its trailing newlines."
  [s]
  (loop [s (or s "")] (if (str/ends-with? s "\n") (recur (.slice s 0 (dec (.-length s)))) s)))

(defn- lines [s] (if (or (nil? s) (= s "")) [] (str/split s #"\n" -1)))

(defn- pad7
  "printf '%-7s': `s` padded with spaces to 7 bytes."
  [s]
  (str s (apply str (repeat (max 0 (- 7 (.-length s))) " "))))

;; ── the front as a child process ─────────────────────────────────────────────────────────────────────────────────────

(defn front-module
  "The front's own module: VS_FRONT, else <vsroot>/src/vs/main/front.wasm (aot/vs.c's rule)."
  [ctx]
  (or (env ctx "VS_FRONT") (str (:vsroot ctx) "/src/vs/main/front.wasm")))

(defn- front-argv [ctx words]
  (vec (concat [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" (front-module ctx)] words)))

(defn- child-env
  "The context's environment as a child's overrides (a name the context unsets is unset there too), with the tree,
   the working directory and the front's module from the context — a child never depends on its parent's process
   environment for them."
  [ctx]
  (-> (into {} (map (fn [[k v]] [k (if (or (nil? v) (= v "")) nil v)]) (:env ctx)))
      (assoc "VSROOT" (:vsroot ctx) "PWD" (:pwd ctx) "VS_FRONT" (front-module ctx))))

(defn- compile-jobs-share
  "VS_COMPILE_JOBS for each of `jobs` files run at once: the context's own when it sets one, else the online CPUs
   divided among the files (at least 1). A compile runs its windows VS_COMPILE_JOBS at a time, the online CPUs when
   unset (build.vs jobs), so N files at once ran N x CPUs window processes. MEASURED before (2026-12-04, the suite at
   35c8fc3e0f6, --jobs 3 on 4 CPUs): up to twelve window processes at once, and 126 of 687 files walled at the compile's
   60 s bound."
  [ctx jobs]
  (or (when-let [v (env ctx "VS_COMPILE_JOBS")] (when (re-matches #"[0-9]+" v) v))
      (let [r (h/proc-run ["getconf" "_NPROCESSORS_ONLN"] {:out :capture :err :null :in :null})
            n (when (= 0 (:exit r)) (parse-long (str/trim (or (:out r) ""))))]
        (str (max 1 (quot (if (and n (pos? n)) n 2) jobs))))))

;; ── symbolize ────────────────────────────────────────────────────────────────────────────────────────────────────────

(declare symbolize-names)

(defn symbolize
  "symbolize: each `<wasm function N>` of `text` named by the names file's row N (kept when it has none), each
   `function[N]` followed by `::<name>` (a `function[N]::` kept as written)."
  [text names-file]
  (symbolize-names text (or (fs/read-text names-file) "")))

(defn symbolize-names
  "symbolize over the names file's text."
  [text names-text]
  (let [nm (into {} (keep (fn [l] (let [i (str/index-of l "\t")] (when i [(subs l 0 i) (subs l (inc i))])))
                          (lines names-text)))
        line (fn [s]
               (loop [s s out ""]
                 (if-let [m (re-find #"<wasm function [0-9]+>|function\[[0-9]+\](::)?" s)]
                   (let [t (if (string? m) m (first m))
                         i (str/index-of s t)
                         pre (subs s 0 i)
                         s (subs s (+ i (count t)))
                         n (str/replace t #"[^0-9]" "")]
                     (cond (str/starts-with? t "<wasm") (recur s (str out pre (get nm n t)))
                           (str/ends-with? t "::") (recur s (str out pre t))
                           :else (recur s (str out pre t (if (contains? nm n) (str "::" (get nm n)) "")))))
                   (str out s))))]
    (str/join "\n" (map line (lines text)))))

;; ── the suite's files ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- fixture?
  "A file or directory whose name is a line of the `.vs-test-fixtures` file in its own directory (grep -Fx)."
  [f]
  (let [fx (str (fs/dirname f) "/.vs-test-fixtures")]
    (boolean (when (fs/file? fx) (some (fn [l] (= l (fs/basename f))) (lines (fs/read-text fx)))))))

(defn- walk
  "`find <dir> -type f \\( -name '*.vs' -o -name '*.cljs' \\)`: every such file under `dir`, at any depth (directories
   entered as stat reads them), less the directories a `.vs-test-fixtures` beside them names (other drivers' inputs:
   test/xfail, test/hosts, test/kernels, the trees under test/fixtures)."
  [dir]
  (mapcat (fn [nm]
            (let [p (str dir "/" nm)]
              (cond (fs/directory? p) (if (fixture? p) [] (walk p))
                    (and (fs/file? p) (or (str/ends-with? nm ".vs") (str/ends-with? nm ".cljs"))) [p]
                    :else [])))
          (or (fs/list-names dir) [])))

(defn- matches?
  "grep -E: does the pattern match anywhere in `s` (a pattern the dialect refuses matches nothing)."
  [p s]
  (boolean (try (re-find (re-pattern p) s) (catch :default _ false))))

(defn suite-files
  "test_mode's discovery: the suite's files in byte order (LC_ALL=C sort), less the fixtures, those any pattern
   matches (all when none is given) — each as `find <dir>` prints it (the directory as given, `shown`, its files
   read through the absolute `dir`): [[shown absolute]…]."
  [shown dir pats]
  (vec (keep (fn [f] (let [sf (str shown (subs f (count dir)))]
                       (when (and (not (fixture? f)) (or (empty? pats) (some (fn [p] (matches? p sf)) pats)))
                         [sf f])))
             (sort (walk dir)))))

;; ── test_kernel_modules ──────────────────────────────────────────────────────────────────────────────────────────────

(defn- newer-than? [inputs dest]
  (let [t (fs/mtime dest)] (boolean (some (fn [p] (let [m (fs/mtime p)] (and m t (> m t)))) inputs))))

(defn kernel-modules!
  "test_kernel_modules: a suite outside the tree whose files (or their libraries outside the tree) :require-wasm a
   standalone kernel module gets <suite>/<m>.wasm built (scripts/kernel-module-build) when absent or older than an
   input; the tree's own suite needs none."
  [ctx dir files]
  (let [v (:vsroot ctx)
        dir (when-not (or (= dir v) (fs/under? dir v)) (fs/cd-pwd (:pwd ctx) dir))]
    (when dir
      (let [kw (str v "/src/vs/kernel/wasm")
            vsin (fn [d] (map (fn [n] (str d "/" n)) (filter (fn [n] (str/ends-with? n ".vs")) (or (fs/list-names d) []))))
            inputs (concat (vsin kw) (vsin (str v "/src/vs/wasm"))
                           [(str v "/scripts/kernel-module-build") (str v "/scripts/kernel-rebuild") (str v "/scripts/vs-wasm-leg")
                            (str kw "/valuescript.wasm")])
            ctx (if (env ctx "VS_SOURCE_DIR") ctx (assoc-in ctx [:env "VS_SOURCE_DIR"] dir))
            mods (sort (distinct
                        (for [f files
                              g (cons f (c/lib-chain ctx f))
                              :when (not (or (= g v) (fs/under? g v)))
                              :let [t (or (fs/read-text g) "")]
                              :when (str/includes? t ":require-wasm")
                              m (re-seq #":from \"([a-z0-9_]+)\.wasm\"" t)]
                          (second m))))]
        (doseq [m mods :when (fs/file? (str kw "/" m "_module.vs"))]
          (let [dest (str dir "/" m ".wasm")]
            (when (or (not (fs/file? dest)) (newer-than? inputs dest))
              (b/errln! ctx (str "test: building standalone kernel module " m ".wasm into the suite dir " dir " (kernel-module-build)"))
              (let [r (h/proc-run ["bash" "scripts/kernel-module-build" "--out" dir m] {:cwd v :in :null :out :capture :err :capture})]
                (b/err! ctx (str (:out r) (:err r)))
                (when-not (= 0 (:exit r))
                  (b/errln! ctx (str "test: kernel-module-build " m " failed — compiles requiring it will refuse, named by the analyzer")))))))))))

;; ── test_one ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- marker-timeout
  "The file's `;; vs-test-timeout: N` in its first 20 lines, or nil."
  [text]
  (some (fn [l] (when-let [m (re-find #"vs-test-timeout: ([0-9]+)" l)] (parse-long (second m))))
        (take 20 (lines text))))

(defn- marker-tier
  "The file's `;; vs-test-tier: <tier>` (or `vs-test-engine: <tier>`) in its first 20 lines, or nil."
  [text]
  (some (fn [l]
          (or (when-let [m (re-find #"vs-test-tier: +(native|interp)" l)] (second m))
              (when-let [m (re-find #"vs-test-engine: +(native|interp)" l)] (second m))))
        (take 20 (lines text))))

(defn marker-host
  "The file's `;; vs-test-host: native` in its first 20 lines -> :native: its run is started with the vs.host bridge on
   (vs-load.c --host: proc, net, fetch, timer, sql), so its tests may start programs. nil without the line: the run has no
   host, `(vs.host/served)` is empty and every op is refused, which the suite's own tests of a missing host rely on.
   `native` is the one value; a line that says anything else is no marker and is not passed over: {:bad <what it says>}."
  [text]
  (some (fn [[i l]]
          (when-let [m (re-find #"^;+[ \t]*vs-test-host\b(.*)$" l)]
            (if (re-find #"^:[ \t]+native[ \t]*$" (second m))
              :native
              {:bad (str "line " (inc i) ", `" (str/trim l) "`: the one value is `;; vs-test-host: native`")})))
        (map-indexed vector (take 20 (lines text)))))

(def ask-for-a-host
  "`vs test` runs a file without a host; the line `;; vs-test-host: native` in its first 20 lines gives it one")

(defn- bounded
  "`timeout <s> argv…`: its exit code, stdout and stderr captured; {:exit :out :err}."
  [ctx s argv opts]
  (h/proc-run (vec (concat ["timeout" (str s)] argv)) (merge {:in :null :out :capture :err :capture} opts)))

(defn- first-line [re text] (some (fn [l] (when (re-find re l) l)) (lines text)))

(def said-lines 60)
(defn- said
  "The lines a file whose checks failed printed, its summary line left out: `is` prints each failing check (macros.vs
   m08-report), so these name the check, what it expected and what it got. The last said-lines of them, a long line cut."
  [out]
  (let [ls (vec (remove (fn [l] (or (= l "") (re-find #"^[0-9]+ passed, [0-9]+ failed$" l))) (lines out)))
        n (count ls)
        cut (fn [l] (if (> (count l) 400) (str (subs l 0 400) " …") l))]
    (vec (concat (when (> n said-lines) [(str "(" (- n said-lines) " earlier lines not shown: vs run the file for all of them)")])
                 (map cut (take-last said-lines ls))))))

(defn refused-ops
  "The refusals among a file's failed checks, for a run without a host: `is` catches the throw and counts it (macros.vs
   m08-guard), so the program goes on to its end and prints no RUN-TRIP line; the check's line ends in the refusal."
  [out]
  (vec (keep (fn [l] (when-let [m (re-find #"^ *ERROR: .* threw (no host serves op family :[^ ]+)$" l)] (second m))) (lines out))))

(defn checks-verdict
  "The verdict of a run that came to its end, by its summary line (nil: none). A file with no host in which no check passed
   and every failed one is a refused op could not run: it is walled, as the file is whose throw ended it, and told of the
   line. Any other failed check, or one that passed, and it is FAIL, with every failed check's own text under it."
  [host out summary]
  (let [[_ p f] (when summary (last (re-seq #"([0-9]+) passed, ([0-9]+) failed" summary)))
        ops (if host [] (refused-ops out))]
    (cond (or (nil? f) (= "0" f)) "PASS"
          (and (= "0" p) (seq ops) (= f (str (count ops)))) (str "WALLED(run: " (str/join ", " (distinct ops)) "; " ask-for-a-host ")")
          :else "FAIL")))

(defn test-one
  "test_one: one file's compile and run in a scratch directory of its own, the verdict as the bash reads it —
   {:kind PASS|FAIL|WALLED :nrow <unresolved callee rows> :line <the verdict line>}, and for a file whose checks failed
   :said <what the program printed>: each failing check's own text, its expected and its actual value in it."
  [ctx f dir tmo core]
  (let [text (or (fs/read-text f) "")
        host (marker-host text)
        ftmo (let [m (marker-timeout text)] (if (and m (> m tmo)) m tmo))
        ;; THE COMPILE'S BOUND, apart from the run's: VS_TEST_COMPILE_TIMEOUT (default 600 s), raised by the file's marker
        ;; as the run's is. A compile's time follows the source it composes, not the test: MEASURED (2026-12-04, alone on
        ;; 4 CPUs, load 2-3) binary_abi_test.vs composes 36 sources of java.io / java.net / java.nio shims, 653,612 B,
        ;; compiled in 104 windows in 100.9 s; bidi_test.cljs 132.1 s. Under --jobs 3 each compile has one CPU for its
        ;; windows (compile-jobs-share), and at the run's 60 s bound 180 of the suite's 860 files walled at their compile
        ;; (the suite at 35c8fc3e0f6), so no verdict was read for them
        ctmo (let [c (or (when-let [v (env ctx "VS_TEST_COMPILE_TIMEOUT")] (parse-long v)) 600)] (if (> ftmo c) ftmo c))
        t (or (fs/temp-dir (b/tmpdir ctx) "tmp") (b/die "test: no scratch directory" 1))
        base (fs/basename f)
        stem (fs/stem base)
        src (str t "/" base)
        rel (if (fs/under? f dir) (subs f (inc (count dir))) f)
        line (fn [verdict summary] (str (pad7 verdict) " " rel (if (and summary (not= summary "")) (str "  (" summary ")") "")))]
    (try
      (fs/copy-file f src)
      (let [ctx (-> ctx
                    (assoc-in [:env "VS_PROGRAM_COPY"] src)
                    (assoc-in [:env "VS_PROGRAM_SOURCE"] (str (fs/dirname f) "/" base))
                    (assoc-in [:env "VS_SOURCE_DIR"] (fs/dirname f))
                    (assoc-in [:env "VS_GIT_ROOTS"] nil)
                    (assoc :memo (atom {})))
            pre (try {:ctx (b/git-prefetch ctx src)}
                     (catch :default e
                       (if (= 3 (:vs.main/exit (ex-data e))) {:why (ex-message e)} (throw e))))]
        (if-let [why (or (:bad host) (:why pre))]
          (if (:bad host)
            {:kind "FAIL" :nrow 0 :line (line (str "FAIL(" why ")") nil)}
            (let [w (str/replace (let [s (str why "\n")] (.slice s 0 (min 300 (.-length s)))) "\n" " ")]
              {:kind "WALLED" :nrow 0 :line (line (str "WALLED(compile rc 3: " (if (= w "") "git fetch failed" w) ")") nil)}))
          (let [ctx (b/served-ctx (b/table-ctx (:ctx pre)) src)   ; THE SERVED STREAM, decided before the chain is walked
                comp (b/compose ctx src)
                sink (atom "")
                missing (b/missing-ns-row (assoc ctx :sink-out sink :sink-err sink) src)
                bytes (+ (or (fs/size src) 0) (if (:pre comp) (inc (or (fs/size (:pre comp)) 0)) 0))
                wb (let [v (env ctx "VS_COMPILE_WINDOW_BYTES")] (if v (parse-long v) 327680))
                served (env ctx "VS_EVE_STREAM_USE")
                [rc out]
                (cond
                  missing [75 (strip-nl @sink)]
                  ;; a SERVED compile (VS_EVE_STREAM_USE) is windowed, as build.vs compile-here's is: only the windowed link
                  ;; joins the stream, and the chain (compose) already left out every namespace the stream carries.
                  ;; MEASURED before (2026-12-08, a probe pair with no core beside it, core-usable? false):
                  ;; text_cursor_test.vs and tatwd_u3_view_test.vs — small, served by the Java prelude's stream —
                  ;; compiled in-process, rc 0 with vs.interop's callees unresolved, and read
                  ;; `WALLED(run: form 48 vs.interop/invoke)` and `WALLED(run: … vs.interop/class-of)`, where `vs run` of
                  ;; the same files (compile-here) passed 69 and 41 of their assertions
                  (or served (> bytes wb) core)
                  ;; THE BOUNDED CHILD'S SCRATCH IS THIS FILE'S (P, 2026-12-09): the compile's TMPDIR is `t`, so what it makes
                  ;; there (build.vs compile-session's vs-session-compile.*, the windows' vs-windows.*, vs-libserved.*) goes
                  ;; with `t` in the finally below — a child the bound kills never reaches its own `done`. MEASURED before (a
                  ;; box's /tmp, 2026-12-09 9:15 AM ET): 22 vs-session-compile.* directories, 1.0 GB, each a compile cut off
                  ;; (one with its rows and link written and no `done`, one in its session run with no rows), and a landing
                  ;; stopped at its disk line before its link
                  ;; THE OVERFLOW MODE (`vs test --long-overflow throw`: the context's :long-overflow, build.vs
                  ;; ovf-words) goes to the child as a word after the file — the command line, never the environment
                  (let [r (bounded ctx ctmo (front-argv ctx (into [(if (or served (> bytes wb)) "--compile-windowed" "--compile-core") src]
                                                                (when (= "throw" (:long-overflow ctx)) ["throw"])))
                                   {:env (assoc (child-env ctx) "TMPDIR" t)})]
                    [(:exit r) (strip-nl (str (:out r) (:err r)))])
                  :else
                  (let [_ (b/native-build! ctx (b/artifact ctx))
                        r (bounded ctx ctmo (concat [(b/aot ctx)] (b/builder-argv ctx t "compile" nil (:dirs comp) base)
                                                    [(b/artifact ctx) "compile"] (b/ovf-words ctx) (:toks comp) [base])
                                   {})
                        pol (atom "")
                        rc (b/unres-policy (assoc ctx :sink-out pol :sink-err pol) (or (:err r) "") (:exit r)
                                           (str t "/" stem ".wasm") (str t "/" stem ".names"))
                        o (strip-nl (:out r))]
                    [rc (str o (if (= o "") "" "\n") (strip-nl @pol))]))
                nrow (count (filter (fn [l] (str/starts-with? l "unresolved callee ")) (lines out)))
                out (symbolize out (str (.slice (b/artifact ctx) 0 (- (.-length (b/artifact ctx)) 5)) ".names"))
                module (str t "/" stem ".wasm")]
            (if (or (not= rc 0) (not (fs/file? module)))
              ;; a compile that took THE SESSION (build.vs compile-session) failed on its own rows, which it prints first: its
              ;; E row, else its missing p.rec. Its V rows (`V <id> <form> <len> …`, boot.vs ses_row) are no gap rows: the
              ;; prelude's load is request 5, form 0, so `^V [0-9]+ 0 ` read every session failure as `V 5 0 … #'user/-vs-test-pass`
              ;; (MEASURED 2026-12-04, the suite at 35c8fc3e0f6: macro_parity, ptab_concurrent_extend, protocol_extend_concurrent,
              ;; cc_auto_03, r19_anode_aux_table)
              (let [why (or (if (= rc 124) (str "timeout " ctmo "s")
                              (or (first-line #"^vs: compile: session: E row fails the compile: " out)
                                  (first-line #"^vs: session compile of " out)
                                  (first-line #"^(L 0 |X |V [0-9]+ 0 )" out)))
                            (when-let [l (first-line #"^ +[0-9]+: 0x[0-9a-f]+ - " out)] (str "trap in " (str/replace l #".* - " ""))))]
                {:kind "WALLED" :nrow nrow :line (line (str "WALLED(compile rc " rc (if why (str ": " why) "") ")") nil)})
              (let [names (str t "/" stem ".names")
                    opts (vec (concat (b/repl-source-args ctx f) ["--dir" (str (:pwd ctx) "::/")]))
                    ;; THE MODULE'S NATIVE OBJECT IS BUILT UNDER THE COMPILE'S BOUND, not the run's: a run on the native
                    ;; engine (a REPL-mode file's --env, a `vs-test-tier: native` file) built it on its first run, inside
                    ;; the run's bound. MEASURED (2026-12-04, load ~14, the shipped pair): def_elision_world_test.vs under
                    ;; ^{:vs/repl true} links a 16,888,437 B module (the REPL engine in it); its `vs-aot --build` took
                    ;; ~154 s, its run then 1 s — where the suite (35c8fc3e0f6) read threading_qualified_heads, tl_04a and
                    ;; up1_ns_reflection FAIL(timeout 60s) and pkt_c2_eval_repl's 240 s bound run out.
                    ;; ON EVERY TIER, AND BEFORE THE ARGV IS CHOSEN (U3 §4, 2026-12-16): the build ran only when the argv
                    ;; was vs-aot already, so on the interpreter tier `vs-interp --promote`'s background build ran inside
                    ;; the run's bound, and vs-interp does not wait for it (its build outlives a program that ends first).
                    ;; Built first, program-argv's WARM IS NATIVE runs the module natively from its start, as on a warm box.
                    ;; A file whose marker asks for the interpreter is not built; a build that fails leaves the module
                    ;; unbuilt, and the interpreter runs it as before. MEASURED before (pair a0388bd686e1352b, 4 CPUs,
                    ;; nothing else running, VS_TEST_TIMEOUT=600): u3_effect_rows_test.vs with its own cache entries
                    ;; aside, compile 60.4 s and run 139.5 s (513 C texts, 418 objects and a 27.8 MB module.so built in
                    ;; the run), where a warm box's run took 3.1 s — the first run read FAIL(timeout 120s)
                    ;; A FILE THAT ASKS FOR A HOST (marker-host) runs on the native engine, the one that has the bridge;
                    ;; its files are the others' (the working directory at /), so a relative name is the same file to it and
                    ;; to a program it starts
                    _ (when (or host (not= "interp" (marker-tier text))) (bounded ctx ctmo [(b/aot ctx) "--build" module] {}))
                    native (fn [] (vec (concat [(b/aot ctx)] (when host ["--host"]) (if (fs/file? names) ["--names" names] []) opts [module])))
                    argv (if host (native) (b/program-argv ctx opts module [] (or (marker-tier text) "interp")))
                    r (bounded ctx ftmo (if (= (first argv) (b/aot ctx)) (native) argv) {})
                    ;; an uninterpretable module (rc 70) or a trap (rc 134) on the interpreter tier falls back to native
                    r (if (and (not= (first argv) (b/aot ctx))
                               (or (= 70 (:exit r)) (and (= 134 (:exit r)) (fs/file? names))))
                        (bounded ctx ftmo (native) {})
                        r)
                    rc (:exit r)
                    out (symbolize (strip-nl (str (:out r) (:err r))) names)
                    report (some (fn [l] (when-let [m (re-matches #" +[0-9]+ +0x[0-9a-f]+  (.*)" l)]
                                           (str/replace (second m) #"  \(function [0-9]+\)$" "")))
                                 (lines out))
                    summary (last (filter (fn [l] (re-find #"[0-9]+ passed, [0-9]+ failed" l)) (lines out)))
                    verdict
                    (cond
                      (= rc 0) (checks-verdict host out summary)
                      ;; the bound the run had, the file's marker raising the suite's: scope_threads_test.vs (marker 300) read
                      ;; `FAIL(timeout 60s)` in the suite at 35c8fc3e0f6 (2026-12-04), bounded at 300 s
                      (= rc 124) (str "FAIL(timeout " ftmo "s)")
                      (str/includes? out "WebAssembly translation error")
                      (let [fnm (when-let [m (re-find #"function\[[0-9]+\]::[^ ]+" out)] (str/replace m #".*::" ""))
                            why (when-let [m (re-find #"Invalid input WebAssembly code at offset [0-9]+: .*" out)]
                                  (str/replace m #"^Invalid input WebAssembly code at offset [0-9]+: " ""))]
                        (str "WALLED(invalid module: " (if fnm (str fnm ": ") "") why ")"))
                      (first-line #"^RUN-TRIP " out)
                      (str "WALLED(run: " (subs (first-line #"^RUN-TRIP " out) 9)
                           (if (and (not host) (re-find #"no host serves op family" out)) (str "; " ask-for-a-host) "") ")")
                      (or (= rc 134) (str/includes? out "wasm trap"))
                      (let [l (first-line #"^ +[0-9]+: 0x[0-9a-f]+ - " out)]
                        ;; wasmtime's frame `N: 0x… - <unknown>!<name>`, or THE TRAP REPORT's innermost frame (vs-load
                        ;; --names) written as wasmtime writes a frame of a module with no name section
                        (str "WALLED(run trap" (cond l (str ": " (str/replace l #".* - " "")) report (str ": <unknown>!" report) :else "") ")"))
                      :else (str "FAIL(rc " rc ")"))]
                (cond-> {:kind (first (str/split verdict #"\(")) :nrow nrow
                         ;; a file walled for its host says no counts, as one a throw ended
                         :line (line verdict (when-not (and (= rc 0) (str/starts-with? verdict "WALLED")) summary))}
                  (= verdict "FAIL") (assoc :said (cond-> (said out)
                                                    (and (not host) (seq (refused-ops out))) (conj (str "(" ask-for-a-host ")"))))))))))
      (finally (fs/rm-rf t)))))

(defn- result-text [r] (str (:kind r) "\n" (:nrow r) "\n" (:line r) "\n" (str/join (map (fn [l] (str l "\n")) (:said r)))))

(defn- read-result [p]
  (when-let [t (fs/read-text p)]
    (let [[k n l & more] (lines t)]
      ;; the text ends in a newline, so its last piece is empty and no line of what the program said
      (when l {:kind k :nrow (or (parse-long n) 0) :line l :said (vec (butlast more))}))))

(defn test-one-to
  "`--test-one <file> <result> <dir> <timeout> <core>` (a --jobs child): test_one's result written to <result>.tmp and
   moved to <result>."
  [ctx f res dir tmo core]
  (let [r (test-one ctx f dir tmo core)]
    (fs/write-file (str res ".tmp") (result-text r))
    (fs/rename (str res ".tmp") res)
    0))

;; ── test_leg ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- test-leg
  "test_leg: the command's exit 0 is PASS, anything else FAIL — its output to <log>; on FAIL its last 8 lines on stderr."
  [ctx name log argv]
  (let [r (h/proc-run argv {:in :null :out :file :out-file log :err :file :err-file (str log ".err")})
        all (str (or (fs/read-text log) "") (or (fs/read-text (str log ".err")) ""))]
    (fs/write-file log all)
    (if (= 0 (:exit r))
      "PASS"
      (do (b/err! ctx (str "  LEG-FAIL " name " (rc " (:exit r) "): " (str/join " " argv) "\n"
                           (str/join (map (fn [l] (str "    " l "\n")) (take-last 8 (lines (strip-nl all)))))))
          "FAIL"))))

;; ── the clock in ET, the receipt's JSON ──────────────────────────────────────────────────────────────────────────────

(defn- civil
  "[year month day] of the day `d` days after 1970-01-01 (proleptic Gregorian)."
  [d]
  (let [z (+ d 719468)
        era (quot (if (>= z 0) z (- z 146096)) 146097)
        doe (- z (* era 146097))
        yoe (quot (- doe (quot doe 1460) (- (quot doe 36524)) (quot doe 146096)) 365)
        y (+ yoe (* era 400))
        doy (- doe (- (+ (* 365 yoe) (quot yoe 4)) (quot yoe 100)))
        mp (quot (+ (* 5 doy) 2) 153)
        dd (inc (- doy (quot (+ (* 153 mp) 2) 5)))
        m (if (< mp 10) (+ mp 3) (- mp 9))]
    [(if (<= m 2) (inc y) y) m dd]))

(defn- days-from-civil [y m d]
  (let [y (if (<= m 2) (dec y) y)
        era (quot (if (>= y 0) y (- y 399)) 400)
        yoe (- y (* era 400))
        doy (+ (quot (+ (* 153 (+ m (if (> m 2) -3 9))) 2) 5) (dec d))
        doe (+ (* 365 yoe) (quot yoe 4) (- (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn- nth-sunday
  "The day number of the n-th Sunday of month m in year y (n 1 or 2)."
  [y m n]
  (let [d1 (days-from-civil y m 1)
        wd (mod (+ d1 4) 7)]   ; 1970-01-01 was a Thursday (4)
    (+ d1 (mod (- 7 wd) 7) (* 7 (dec n)))))

(defn et-stamp
  "`TZ=America/New_York date '+%Y-%m-%d %I:%M %p ET'` of the epoch milliseconds `ms`: EDT (UTC-4) from the second
   Sunday of March 07:00 UTC to the first Sunday of November 06:00 UTC, else EST (UTC-5)."
  [ms]
  (let [s (quot ms 1000)
        [y _ _] (civil (quot s 86400))
        dst? (and (>= s (+ (* 86400 (nth-sunday y 3 2)) (* 7 3600))) (< s (+ (* 86400 (nth-sunday y 11 1)) (* 6 3600))))
        l (- s (* 3600 (if dst? 4 5)))
        [y m d] (civil (quot l 86400))
        sec (mod l 86400)
        hh (quot sec 3600) mi (quot (mod sec 3600) 60)
        h12 (let [h (mod hh 12)] (if (= h 0) 12 h))
        two (fn [n] (if (< n 10) (str "0" n) (str n)))]
    (str y "-" (two m) "-" (two d) " " (two h12) ":" (two mi) " " (if (< hh 12) "AM" "PM") " ET")))

(defn- json-str
  "Python's json.dumps of a string with ensure_ascii=False."
  [s]
  (str "\""
       (str/join (map (fn [ch]
                        (let [c (.charCodeAt ch 0)]
                          (cond (= c 34) "\\\"" (= c 92) "\\\\" (= c 10) "\\n" (= c 13) "\\r" (= c 9) "\\t"
                                (= c 8) "\\b" (= c 12) "\\f"
                                (< c 32) (str "\\u00" (nth "0123456789abcdef" (quot c 16)) (nth "0123456789abcdef" (rem c 16)))
                                :else ch)))
                      (map str (seq s))))
       "\""))

(defn- json
  "Python's json.dump(…, indent=2, ensure_ascii=False) of strings, integers, [k v] pair vectors (objects, in order)
   and lists, at `depth`."
  [x depth]
  (let [ind (fn [d] (apply str (repeat (* 2 d) " ")))]
    (cond
      (string? x) (json-str x)
      (number? x) (str x)
      (and (map? x) (:obj x)) (if (empty? (:obj x)) "{}"
                                  (str "{\n" (str/join ",\n" (map (fn [[k v]] (str (ind (inc depth)) (json-str k) ": " (json v (inc depth)))) (:obj x)))
                                       "\n" (ind depth) "}"))
      :else (if (empty? x) "[]"
                (str "[\n" (str/join ",\n" (map (fn [v] (str (ind (inc depth)) (json v (inc depth)))) x)) "\n" (ind depth) "]")))))

(defn- rel [ctx p] (if (fs/under? p (:vsroot ctx)) (subs p (inc (count (:vsroot ctx)))) p))

(defn test-rebank
  "test_rebank: the receipt written from the green run just made (beside it, then moved: whole or unchanged)."
  [ctx receipt nfiles npass nfail nwalled jobs tmo up1 ep rows]
  (let [now (et-stamp ((or (:now ctx) (fn [] 0))))
        art (b/artifact ctx) core (b/core ctx)
        g (fn [args] (h/proc-run (vec (concat ["git" "-C" (:vsroot ctx)] args)) {:in :null :out :capture :err :null}))
        head (let [r (g ["rev-parse" "--short=10" "HEAD"])] (if (= 0 (:exit r)) (strip-nl (:out r)) ""))
        dirty (let [r (h/proc-run ["git" "status" "--porcelain" "--" "."] {:cwd (:vsroot ctx) :in :null :out :capture :err :null})]
                (not= "" (or (first (lines (:out r))) "")))
        head (if dirty (str head "+dirty") head)
        rows (vec (filter (fn [l] (not= "" (str/trim l))) rows))
        verdicts (reduce (fn [acc r] (let [k (first (str/split (str/trim (first (str/split r #"\(" 2))) #"[ \t]+"))
                                           i (some (fn [[j [kk _]]] (when (= kk k) j)) (map-indexed vector acc))]
                                       (if i (update-in acc [i 1] inc) (conj acc [k 1]))))
                         [] rows)
        rec {:obj [["command" (str "VS_TEST_TIMEOUT=" tmo " vs/bin/vs test --jobs " jobs " --rebank")]
                   ["summary" (str "VS-TEST: files=" nfiles " pass=" npass " fail=" nfail " walled=" nwalled
                                   " up1-smoke=" up1 " eval-parity=" ep)]
                   ["files" nfiles] ["pass" npass] ["fail" nfail] ["walled" nwalled] ["rc" 0]
                   ["legs" {:obj [["up1-smoke" up1] ["eval-parity" ep]]}]
                   ["artifact" (rel ctx art)] ["artifact_sha256" (b/file-sha ctx art)]
                   ["core" (rel ctx core)] ["core_sha256" (if (fs/file? core) (b/file-sha ctx core) "")]
                   ["commit" head]
                   ["commit_means" "the HEAD the run was measured on; the receipt is committed in its child (+dirty: uncommitted changes under vs/)"]
                   ["measured_et" (str now " (banked by `vs test --rebank` from a full green run)")]
                   ["verdicts" {:obj verdicts}]
                   ["rows" rows]]}
        tmp (str receipt ".tmp." (fs/unique))]
    (cond
      (not (fs/write-file tmp (str (json rec 0) "\n")))
      (do (fs/unlink tmp) (b/errln! ctx (str "VS-TEST: --rebank could not write " receipt " (unchanged)")) false)
      (not (fs/rename tmp receipt))
      (do (fs/unlink tmp) (b/errln! ctx (str "VS-TEST: --rebank could not move the receipt into place (" receipt " unchanged)")) false)
      :else (do (b/out! ctx (str "VS-TEST: --rebank wrote " (rel ctx receipt) ": files=" nfiles ", " now "\n")) true))))

;; ── test_mode ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn test-mode
  "test_mode, after vs.main's checks of its argv: the discovery, --list, the kernel modules, each file's verdict (in
   discovery order, as soon as every file before it is in; --jobs N files at a time), the unresolved-callee line, the
   legs, the summary, --rebank's receipt; the exit code."
  [ctx {:keys [options patterns dir jobs]}]
  (b/check-env* ctx)
  (let [ctx (b/table-ctx ctx)
        shown dir
        dir (fs/absolute (:pwd ctx) dir)
        tmo (or (when-let [v (env ctx "VS_TEST_TIMEOUT")] (parse-long v)) 60)
        jobs-word jobs
        jobs (parse-long jobs)
        verbose (:verbose options)
        rebank (:rebank options)
        receipt (or (env ctx "VS_TEST_RECEIPT") (str (:vsroot ctx) "/.vs-test-receipt.json"))
        ;; the two legs run their own commands in the default mode: a `--long-overflow throw` run of the suite is the
        ;; files alone (the legs are the default run's)
        legs (not (or (seq patterns) (= "0" (get (:env ctx) "VS_TEST_LEGS")) (= "throw" (:long-overflow ctx))
                      (and (env ctx "VS_TEST_DIR") (not= "1" (get (:env ctx) "VS_TEST_LEGS")))))
        pairs (suite-files shown dir patterns)
        files (mapv second pairs)]
    (cond
      (empty? files)
      (do (b/errln! ctx (str "VS-TEST: files=0 pass=0 fail=0 walled=0 (no .vs test file matched under " dir ")")) 1)
      (:list options) (do (b/out! ctx (str/join (map (fn [[sf _]] (str sf "\n")) pairs))) 0)
      :else
      (let [_ (kernel-modules! ctx dir files)
            _ (b/warm-natives! ctx)   ; THE NATIVE WARM-UP: once per suite, outside every file's bound
            core (b/core-usable? ctx)
            rd (or (fs/temp-dir (b/tmpdir ctx) "tmp") (b/die "test: no scratch directory" 1))
            n (count files)
            st (atom {:next 0 :pass 0 :fail 0 :walled 0 :urows 0 :ufiles 0 :rows []})
            emit! (fn [results]
                    (loop []
                      (let [i (:next @st) r (when (< i n) (get @results i))]
                        (when r
                          (swap! st (fn [s] (-> s (update :next inc) (update :rows conj (:line r))
                                                (update (case (:kind r) "PASS" :pass "FAIL" :fail :walled) inc)
                                                (cond-> (pos? (:nrow r)) (-> (update :urows + (:nrow r)) (update :ufiles inc))))))
                          (when (or verbose (not= "PASS" (:kind r))) (b/out! ctx (str "  " (:line r) "\n")))
                          (when (seq (:said r)) (b/out! ctx (str/join (map (fn [l] (str "      " l "\n")) (:said r)))))
                          (recur)))))
            results (atom {})
            no-verdict (fn [i] {:kind "FAIL" :nrow 0 :line (str (pad7 "FAIL(no verdict)") " "
                                                             (let [f (nth files i)] (if (fs/under? f dir) (subs f (inc (count dir))) f)))})]
        (try
          (if (<= jobs 1)
            (doseq [i (range n)]
              (swap! results assoc i (try (test-one ctx (nth files i) dir tmo core) (catch :default _ (no-verdict i))))
              (emit! results))
            (loop [i 0 running {} cenv nil]
              (cond
                (and (< i n) (< (count running) jobs))
                (let [cenv (or cenv (assoc (child-env ctx) "VS_COMPILE_JOBS" (compile-jobs-share ctx jobs)))
                      res (str rd "/" i ".res")
                      ;; a sixth word, `throw`, hands the child this run's overflow mode (absent for the default)
                      id (h/proc-spawn (front-argv ctx (into ["--test-one" (nth files i) res dir (str tmo) (if core "1" "0")]
                                                             (when (= "throw" (:long-overflow ctx)) ["throw"])))
                                       {:env cenv :in :null :out :null :err :null})]
                  (recur (inc i) (assoc running id [i res]) cenv))
                (seq running)
                (let [w (h/proc-wait nil) [j res] (get running (:id w))]
                  (swap! results assoc j (or (read-result res) (no-verdict j)))
                  (emit! results)
                  (recur i (dissoc running (:id w)) cenv))
                :else nil)))
          (emit! results)
          (let [{:keys [pass fail walled urows ufiles rows]} @st]
            (when (pos? urows)
              (b/errln! ctx (str "unresolved callees: " urows " in " ufiles " file(s) (VS_UNRESOLVED=strict to refuse; `vs compile <file>` lists them)")))
            (let [root (:vsroot ctx)   ; the UP1 harness is this tree's test/up1-conformance (moved from atom.broker 2026-12-04)
                  words (fn [v] (vec (remove (fn [w] (= w "")) (str/split (str/trim v) #"[ \t\n]+"))))
                  [up1 ep] (if legs
                             [(test-leg ctx "up1-smoke" (str rd "/up1.log")
                                        (if-let [v (env ctx "VS_TEST_UP1_CMD")] (words v)
                                                ["bash" (str root "/test/up1-conformance/run") "--smoke" "--check-receipt"
                                                 (or (env ctx "VS_TEST_UP1_RECEIPT") (str root "/test/up1-conformance/receipts/finish-11a577fe.tsv"))
                                                 "--out" (str rd "/up1")]))
                              (test-leg ctx "eval-parity" (str rd "/eval-parity.log")
                                        ;; the leg checks THIS command's answers: the native `vs` beside the engine
                                        ;; (test/eval-parity/run's VS_EVAL_PARITY_VS; its default is bin/vs, the bash's)
                                        (if-let [v (env ctx "VS_TEST_EVAL_PARITY_CMD")] (words v)
                                                ["env" (str "VS_EVAL_PARITY_VS=" (fs/dirname (b/aot ctx)) "/vs")
                                                 "bash" (str (:vsroot ctx) "/test/eval-parity/run")]))]
                             [nil nil])]
              ;; a throw run's summary names its mode, so the two runs of the suite are told apart in one log; the
              ;; default's line is what it was (scripts/tier3 and the receipt read it)
              (b/out! ctx (str "VS-TEST: files=" n " pass=" pass " fail=" fail " walled=" walled
                               (if legs (str " up1-smoke=" up1 " eval-parity=" ep) "")
                               (if (= "throw" (:long-overflow ctx)) " long-overflow=throw" "") "\n"))
              (if (and (= 0 fail) (= 0 walled) (not= "FAIL" up1) (not= "FAIL" ep))
                (if (and rebank (not (test-rebank ctx receipt n pass fail walled jobs-word tmo up1 ep rows))) 1 0)
                (do (when rebank
                      (b/errln! ctx (str "VS-TEST: --rebank refused: the run is not fail=0 walled=0 with both legs PASS; " receipt " is unchanged")))
                    1))))
          (finally (fs/rm-rf rd)))))))
