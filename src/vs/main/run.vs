;; run.vs — the run (ns vs.main.run), BUILD-CUTOVER §5a group 4, and the verbs over groups 3 and 4: scripts/vs-wasm-leg's
;; run_program, eval_source and last_form (the EVAL CONTRACT), run_eval_file_bb and cli_eval_form (`-e`), exec_leg's
;; `count`, the clj grammar's runs (clj_main's staging), cli_detranspile, cli_dwarf and cli_src / src_program / src_run
;; / src_index, ported. vs.main parses a verb; `execute` does its work and answers the exit code.
;;
;; A linked program runs on the native engine as the bash ran it under wasmtime: `<aot> --dir <PWD>::/ <module>
;; <args…>`, stdin, stdout and stderr the front's own (vs.main.build/run-module; its native object built first, the
;; build's messages captured). Differences, each named: a trap is the native engine's report, not wasmtime's, so the
;; bash's trap_frames (which reads wasmtime's `wasm backtrace` through the module's source map) has nothing to read and
;; prints nothing; `--inline-flags` (Cranelift's inliner) has no native counterpart and drops; `vs detranspile --dsl`
;; (wasm2wat's reading, lifted in windows) is not ported — exit 69, named — where wasm2wat is on PATH (absent, the bash's
;; own exit 4 is answered).
;; A user namespace (Clojure's model); text is read by byte through .charCodeAt, .-length and .slice.

(ns vs.main.run
  "The `vs` front's run, eval, -e, count, the clj grammar's runs, detranspile, dwarf and src, in ValueScript, on the
   native engine (BUILD-CUTOVER §5a groups 3 and 4)."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.build :as b]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]
            [vs.main.test :as t]))

(defn- env [ctx k] (c/env ctx k))

(defn- die [msg code] (b/die msg code))

;; ── last_form, eval_source (THE EVAL CONTRACT) ───────────────────────────────────────────────────────────────────────

(defn- ws-end
  "last_form's ws: past blanks (space \\t \\n \\r \\f ,) and `;` comments."
  [s i n]
  (loop [i i]
    (if (>= i n)
      i
      (let [c (.charCodeAt s i)]
        (cond (contains? #{32 9 10 13 12 44} c) (recur (inc i))
              (= c 59) (recur (loop [j i] (if (and (< j n) (not= 10 (.charCodeAt s j))) (recur (inc j)) j)))
              :else i)))))

(defn- tok-end [s i n]
  (loop [i i] (if (and (< i n) (not (contains? #{32 9 10 13 12 44 40 41 91 93 123 125 34 59} (.charCodeAt s i)))) (recur (inc i)) i)))

(declare lf-form)

(defn- lf-str
  "last_form's str: past a string whose text starts at `i` (a `\\` skips the byte after it); bad when unterminated."
  [s i n st]
  (loop [i i] (cond (>= i n) (do (swap! st assoc :bad true) n)
                    (= 92 (.charCodeAt s i)) (recur (+ i 2))
                    (= 34 (.charCodeAt s i)) (inc i)
                    :else (recur (inc i)))))

(defn- lf-coll
  "last_form's coll: past a collection whose forms start at `i` and that `close` closes."
  [s i n st close]
  (loop [i i]
    (if (:bad @st)
      n
      (let [i (ws-end s i n)]
        (if (>= i n)
          (do (swap! st assoc :bad true) n)
          (let [c (.charCodeAt s i)]
            (cond (= c close) (inc i)
                  (contains? #{41 93 125} c) (do (swap! st assoc :bad true) n)
                  (and (= c 35) (< (inc i) n) (= 95 (.charCodeAt s (inc i)))) (recur (lf-form s (ws-end s (+ i 2) n) n st))
                  :else (recur (lf-form s i n st)))))))))

(defn- lf-form
  "last_form's form: the end (exclusive) of the form at `i`; st (an atom) records :bad and :tagged."
  [s i n st]
  (if (>= i n)
    (do (swap! st assoc :bad true) n)
    (let [c (.charCodeAt s i)
          d (if (< (inc i) n) (.charCodeAt s (inc i)) -1)]
      (cond
        (= c 40) (lf-coll s (inc i) n st 41)
        (= c 91) (lf-coll s (inc i) n st 93)
        (= c 123) (lf-coll s (inc i) n st 125)
        (contains? #{41 93 125} c) (do (swap! st assoc :bad true) n)
        (= c 34) (lf-str s (inc i) n st)
        (= c 92) (tok-end s (+ i 2) n)
        (contains? #{39 96 64} c) (lf-form s (ws-end s (inc i) n) n st)
        (= c 126) (lf-form s (ws-end s (if (= d 64) (+ i 2) (inc i)) n) n st)
        (= c 94) (lf-form s (ws-end s (lf-form s (ws-end s (inc i) n) n st) n) n st)
        (= c 35) (cond (= d 123) (lf-coll s (+ i 2) n st 125)
                       (= d 40) (lf-coll s (+ i 2) n st 41)
                       (= d 34) (lf-str s (+ i 2) n st)
                       (= d 39) (lf-form s (ws-end s (+ i 2) n) n st)
                       (= d 95) (lf-form s (ws-end s (lf-form s (ws-end s (+ i 2) n) n st) n) n st)
                       (= d 63) (lf-form s (ws-end s (if (and (< (+ i 2) n) (= 64 (.charCodeAt s (+ i 2)))) (+ i 3) (+ i 2)) n) n st)
                       (= d 35) (tok-end s (+ i 2) n)
                       :else (do (swap! st assoc :tagged true) (lf-form s (ws-end s (tok-end s (inc i) n) n) n st)))
        :else (tok-end s i n)))))

(defn last-form
  "last_form: the reader's top-level forms closely enough to wrap the last one — {:count :start :end :kind :name
   :body} (0-based byte span, end exclusive; kind :wrap an expression, :value a def / defn / defn- / defonce of
   :name, :do a (do …) whose children start at :body, :nil anything else or no form), or :malformed (an unterminated
   string or collection, a stray or mismatched close) or :tagged (the last form holds a tagged literal)."
  [text]
  (let [s (if (or (= text "") (str/ends-with? text "\n")) text (str text "\n"))
        n (.-length s)
        st (atom {:bad false :tagged false})]
    (loop [i 0 cnt 0 ls 0 le 0 lt false]
      (let [i (ws-end s i n)]
        (cond
          (:bad @st) :malformed
          (>= i n)
          (cond
            lt :tagged
            (= cnt 0) {:count 0 :start 0 :end 0 :kind :nil :name "-" :body 0}
            :else
            (let [head-i (ws-end s (inc ls) n)
                  head-j (tok-end s head-i n)
                  head (.slice s head-i head-j)]
              (cond
                (not= 40 (.charCodeAt s ls)) {:count cnt :start ls :end le :kind :wrap :name "-" :body 0}
                (= head "do") {:count cnt :start ls :end le :kind :do :name "-" :body head-j}
                (contains? #{"def" "defn" "defn-" "defonce"} head)
                (let [i (loop [i (ws-end s head-j n)]
                          (if (= 94 (.charCodeAt s i)) (recur (ws-end s (lf-form s (ws-end s (inc i) n) n st) n)) i))
                      nm (.slice s i (tok-end s i n))]
                  (if (or (= nm "") (re-find #"^[0-9:\"\\#(\[{]" nm))
                    {:count cnt :start ls :end le :kind :nil :name "-" :body 0}
                    {:count cnt :start ls :end le :kind :value :name nm :body 0}))
                (or (str/starts-with? head "def")
                    (contains? #{"ns" "in-ns" "require" "use" "import" "refer" "refer-clojure" "alias" "declare" "load"
                                 "load-file" "extend" "extend-type" "extend-protocol"} head))
                {:count cnt :start ls :end le :kind :nil :name "-" :body 0}
                :else {:count cnt :start ls :end le :kind :wrap :name "-" :body 0})))
          (and (= 35 (.charCodeAt s i)) (< (inc i) n) (= 95 (.charCodeAt s (inc i))))
          (recur (lf-form s (ws-end s (+ i 2) n) n st) cnt ls le lt)
          :else
          (do (swap! st assoc :tagged false)
              (let [e (lf-form s i n st)]
                (if (:bad @st) :malformed (recur e (inc cnt) i e (:tagged @st))))))))))

(defn eval-source
  "eval_source: the program `eval` and `-e` compile — `text` with its last value printed by scripts/eval-render.vs
   (`rend`): an expression wrapped where it stands, `(let [vs--eval-v <it>\\n] (println (\\n<rend>\\n vs--eval-v)))`; a
   last (do …)'s children unrolled, its last child taking that place; a def's value, or nil, printed by a form added
   at the end; a malformed or tagged source left as it is."
  [text rend]
  (let [r (last-form text)
        n (.-length text)
        sl (fn [a z] (.slice text (min a n) (min z n)))]
    (cond
      (keyword? r) text
      (= :do (:kind r))
      (str (sl 0 (:start r)) (eval-source (sl (:body r) (dec (:end r))) rend) (sl (:end r) n))
      (= :wrap (:kind r))
      (str (sl 0 (:start r)) "(let [vs--eval-v " (sl (:start r) (:end r)) "\n] (println (\n" rend "\n vs--eval-v)))" (sl (:end r) n))
      :else
      (str text "\n(println (\n" rend "\n " (if (= :value (:kind r)) (:name r) "nil") "))\n"))))

;; ── run_program ──────────────────────────────────────────────────────────────────────────────────────────────────────

;; ── run cache (vs/run-fast, vs/run, vs/run-mesh) ───────────────────────────────────────────────────────────────────

(defn- run-cache-on? [ctx]
  (and (not= "0" (env ctx "VS_RUN_CACHE")) (not= "0" (env ctx "VS_COMPILE_CACHE"))))

(def ^:private run-cache-env-keys
  ["VS_SOURCE_DIR" "VS_LIB_ROOTS" "VS_REPL" "VS_LINK_CORE" "VS_SOURCEMAP" "VS_UNI_FRAME"
   "VS_UNRESOLVED" "VS_COMPILE_WINDOW_BYTES" "VS_COMPILE_WINDOW_SLICE"
   "VS_EVE_STREAM_USE" "VS_LIB_STREAM" "VS_CLI_SESSION_IMAGE" "VS_FRONT" "VALUESCRIPT_PATH"
   "VS_CORE_WASM" "VS_RUN_ENGINE"])

(defn- run-switches-base [ctx extra]
  (str (str/join (map (fn [n] (str " " n "=" (or (env ctx n) ""))) (concat b/guest-switches run-cache-env-keys)))
       extra))

(defn- run-switches-current [ctx abs extra]
  (str (run-switches-base ctx extra)
       (when (b/session-route? ctx abs) (str " session-image=" (b/session-image-id ctx)))))

(defn- run-switches-match? [ctx saved extra]
  (let [base (run-switches-base ctx extra)
        want (if (str/includes? saved " session-image=")
               (str base " session-image=" (b/session-image-id ctx))
               base)]
    (= saved want)))

;; THE KEY NAMES THE BUILDER (2026-11-30): an entry is the tree, the program, the builder's digest (sha16 of its bytes)
;; and, when VS_CLI_SESSION_IMAGE names the image THE SESSION compiles in, that image's digest. Two builders (or two
;; images) of one tree and program are two entries, so an A/B run alternating between them is never served the other's
;; module and keeps both warm. The digests are b/file-sha's, kept by stat signature (THE DIGEST KEPT): a warm lookup
;; stats the builder and reads one small file, it does not hash 19 MB. The implicit images (landed beside the pair, or
;; this box's dev image) are named by the builder's digest already, and the `session-image=` switch carries the rest.
;; MEASURED before (PERF-SCOREBOARD.md §8, Perf-C 2026-11-30 3:24–3:28 AM ET): scripts/mesh-fast's run cache, keyed by
;; tree and program, served the first compile to every later run that named another builder (VALUESCRIPT_PATH) or
;; session image (VS_CLI_SESSION_IMAGE): runs meant for a probe pair measured the shipped pair's module.
(defn run-cache-key
  "The run cache's entry name for the program at `abs` (vs/run-fast and vs/run-mesh): the tree, the program, `b` and
   the builder's sha16, and `s` and the named session image's sha16 when VS_CLI_SESSION_IMAGE is set."
  [ctx abs]
  (str (str/replace (:vsroot ctx) #"/" "%") "@@" (str/replace abs #"/" "%")
       "@@b" (.slice (b/file-sha ctx (b/artifact ctx)) 0 16)
       (when-let [img (env ctx "VS_CLI_SESSION_IMAGE")] (str "@@s" (.slice (b/file-sha ctx img) 0 16)))))

;; the native loader is in the stats beside the builder: it runs the builder's link, so what an entry holds — a threads
;; module, or a refusal — is its answer too. MEASURED (2026-11-27): the loader without fd_pwrite refused every mesh link,
;; and the refusal it cached stood after the loader was fixed (`vs run --workers 4` on one thread until the program
;; changed), the stats of the program, builder and core unchanged
(defn- run-paths-stats [ctx abs]
  (let [ps (vec (distinct (filter (fn [p] (and p (fs/file? p)))
                                  (concat [abs (b/artifact ctx) (b/core ctx) (b/core-modules-file ctx)
                                           (str (fs/dirname (b/aot ctx)) "/vs-load")]
                                          (when-let [f (env ctx "VS_FRONT")] [f])
                                          (when (b/repl-mode? ctx abs)
                                            (let [e (str (:vsroot ctx) "/src/vs/repl/embed.vs")]
                                              (conj (c/lib-chain ctx e) e)))
                                          (c/lib-chain ctx abs)))))
        ss (mapv (fn [p] (or (fs/stat-sig p) "-")) ps)]
    [ps ss]))

(defn- run-stats-hit? [d]
  (when-let [pt (fs/read-text (str d "/paths"))]
    (when-let [st (fs/read-text (str d "/stats"))]
      (let [ps (rd/source-lines pt)
            ss (rd/source-lines st)]
        (and (seq ps)
             (= (count ps) (count ss))
             (every? (fn [[p s]] (= (fs/stat-sig p) s)) (map vector ps ss)))))))

(defn- trim-cache-dir! [root]
  (let [es (remove (fn [nm] (str/starts-with? nm ".")) (or (fs/list-names root) []))]
    (when (> (count es) 80)
      (doseq [e (drop 64 (sort-by (fn [e] (- (or (fs/mtime (str root "/" e)) 0))) es))]
        (fs/rm-rf (str root "/" e))))))

(defn- run-module-exec [ctx file module args capture]
  ;; THE RUN ENGINE: the interpreter tier with promotion (b/run-engine's measurements, 2026-11-24 4:18–4:25 AM ET)
  (let [opts (concat (b/repl-source-args ctx file) ["--dir" (str (:pwd ctx) "::/")])
        argv (b/program-argv ctx opts module args "interp")
        _ (when (= (first argv) (b/aot ctx)) (b/native-build! ctx module))
        r (h/proc-run argv {:in :inherit :out (if capture :capture :inherit) :err :inherit})]
    (if (and (= 70 (:exit r)) (not= (first argv) (b/aot ctx)))
      (let [nav (vec (concat [(b/aot ctx)] opts [module] args))]
        (b/native-build! ctx module)
        (let [r2 (h/proc-run nav {:in :inherit :out (if capture :capture :inherit) :err :inherit})]
          {:exit (:exit r2) :out (or (:out r2) "")}))
      {:exit (:exit r) :out (or (:out r) "")})))

(defn- run-cache-emit-unres! [ctx n]
  (when (pos? n)
    (b/errln! ctx (str "unresolved callees: " n " (VS_UNRESOLVED=strict to refuse; `vs compile <file>` lists them)"))))

(defn- run-fast-hit [ctx abs]
  (when (run-cache-on? ctx)
    (let [d (str (b/cache-home ctx) "/vs/run-fast/" (run-cache-key ctx abs))]
      (when (and (fs/file? (str d "/out.wasm"))
                 (when-let [sw (fs/read-text (str d "/switches"))]
                   (run-switches-match? ctx sw ""))
                 (run-stats-hit? d))
        {:module (str d "/out.wasm")
         :unres (or (parse-long (str/trim (or (fs/read-text (str d "/out.unres")) "0"))) 0)}))))

(defn- run-fast-put! [ctx abs module names unres]
  (when (and (run-cache-on? ctx) (fs/file? module))
    (let [root (str (b/cache-home ctx) "/vs/run-fast")
          k (run-cache-key ctx abs)
          tmp (str root "/.tmp." k "." (fs/unique))
          dst (str root "/" k)
          [ps ss] (run-paths-stats ctx abs)
          sw (run-switches-current ctx abs "")]
      (fs/rm-rf tmp)
      (when (and (fs/mkdirs tmp)
                 (fs/copy-file module (str tmp "/out.wasm"))
                 (or (not (fs/file? names)) (fs/copy-file names (str tmp "/out.names")))
                 (fs/write-file (str tmp "/out.unres") (str unres "\n"))
                 (fs/write-file (str tmp "/paths") (str (str/join "\n" ps) "\n"))
                 (fs/write-file (str tmp "/stats") (str (str/join "\n" ss) "\n"))
                 (fs/write-file (str tmp "/switches") sw))
        (fs/rm-rf dst)
        (when-not (fs/rename tmp dst) (fs/rm-rf tmp))
        (trim-cache-dir! root)))))

(defn- run-sha-get [ctx key]
  (when (and (run-cache-on? ctx) key)
    (let [d (str (b/cache-home ctx) "/vs/run/" key)]
      (when (fs/file? (str d "/out.wasm"))
        {:module (str d "/out.wasm")
         :unres (or (parse-long (str/trim (or (fs/read-text (str d "/out.unres")) "0"))) 0)}))))

(defn- run-sha-put! [ctx key module names unres]
  (when (and (run-cache-on? ctx) key (fs/file? module))
    (let [root (str (b/cache-home ctx) "/vs/run")
          tmp (str root "/.tmp." key "." (fs/unique))
          dst (str root "/" key)]
      (fs/rm-rf tmp)
      (when (and (fs/mkdirs tmp)
                 (fs/copy-file module (str tmp "/out.wasm"))
                 (or (not (fs/file? names)) (fs/copy-file names (str tmp "/out.names")))
                 (fs/write-file (str tmp "/out.unres") (str unres "\n")))
        (when-not (fs/rename tmp dst) (fs/rm-rf tmp))
        (trim-cache-dir! root)))))

(declare mesh-run run-workers with-scratch)

(defn- eval-text
  "`eval`'s program: the file's text with eval-render.vs's print of the last value"
  [ctx text]
  (eval-source text (or (fs/read-text (str (:vsroot ctx) "/scripts/eval-render.vs")) "")))

(defn run-program
  "run_program: the CLI's `run` (and with `mode` :eval its `eval` / `-e`, and the clj grammar's runs) — every program
   run of `vs`. On more than one worker (run-workers: the default, a worker a core) the program runs multi-threaded
   (mesh-run); on one (`--workers 1`, a one-CPU machine) it uses the native run cache when warm (vs/run-fast by stat
   signature for :run, vs/run by compile-cache-key SHA-256 otherwise), on a miss compiles a scratch copy (compile_here)
   and caches the module, then runs it on the native engine with the working directory preopened at /."
  [ctx file mode args capture]
  (let [ctx (b/table-ctx ctx)
        _ (b/check-env* ctx)
        abs (fs/abs-file (:pwd ctx) file)
        sdir (or (env ctx "VS_SOURCE_DIR") (fs/cd-pwd (:pwd ctx) (fs/dirname file)))
        cctx (assoc-in ctx [:env "VS_SOURCE_DIR"] sdir)
        workers (run-workers ctx)]
    (cond
      (and (> workers 1) (= mode :eval))
      (with-scratch ctx "vs-eval"
        (fn [t]
          (let [bn (fs/basename file)
                src (str t "/" (if (or (str/ends-with? bn ".vs") (str/ends-with? bn ".cljs")) bn (str bn ".vs")))]
            (when-not (fs/write-file src (eval-text ctx (or (fs/read-text (b/path ctx file)) "")))
              (die (str "eval: cannot write the program into " t) 1))
            (mesh-run cctx src workers args capture))))
      (> workers 1) (mesh-run cctx file workers args capture)
      :else
    (if-let [hit (when (= mode :run) (run-fast-hit cctx abs))]
      (do (run-cache-emit-unres! ctx (:unres hit))
          (run-module-exec ctx file (:module hit) args capture))
      ;; the scratch copy keeps a .cljs program's extension: its dialect is read from it (compose's file_dialect — THE
      ;; CLJS PRELUDE, #js, js/ shims). MEASURED before: `vs run p.cljs` compiled p.cljs.vs as Clojure — `#js` refused
      ;; ("not supported (no JavaScript host on this runtime)"), clj->js an unresolved callee (RUN-TRIP)
      (let [base (let [bn (fs/basename file)] (if (or (str/ends-with? bn ".vs") (str/ends-with? bn ".cljs")) bn (str bn ".vs")))
            stem (.slice base 0 (.lastIndexOf base "."))
            tmp (or (fs/temp-dir (b/tmpdir ctx) "vs-run") (die "run: no scratch directory" 1))
            src (str tmp "/" base)
            text (or (fs/read-text (b/path ctx file)) "")]
        (try
          (when-not (fs/write-file src (if (= mode :eval) (eval-text ctx text) text))
            (die (if (= mode :eval) (str "eval: cannot write the program into " tmp) (str "run: cannot copy " file " into " tmp)) 1))
          (let [skey (when (run-cache-on? cctx)
                       (b/compile-cache-key cctx src {:run true :smap (not= "0" (env cctx "VS_SOURCEMAP"))} base))]
            (if-let [hit (run-sha-get cctx skey)]
              (do (when (= mode :run)
                    (let [hdir (str (b/cache-home cctx) "/vs/run/" skey)]
                      (run-fast-put! cctx abs (:module hit) (str hdir "/out.names") (:unres hit))))
                  (run-cache-emit-unres! ctx (:unres hit))
                  (run-module-exec ctx file (:module hit) args capture))
              (let [kctx (assoc-in cctx [:env "VS_RUN_COPY"] src)
                    cout (atom "") cerr (atom "")
                    rc (try (b/compile-here (assoc kctx :sink-out cout :sink-err cerr) src)
                            (catch :default e
                              (if-let [x (:vs.main/exit (ex-data e))] (do (swap! cerr str (ex-message e) "\n") x) (throw e))))]
                (cond
                  (or (not= rc 0) (not (fs/file? (str tmp "/" stem ".wasm"))))
                  (do (b/err! ctx @cerr)
                      (when (= rc 0)
                        (die (str "run: the compile completed (rc 0) but wrote no " stem ".wasm — the compile contract (scripts/vs-wasm-leg --help) is unmet by this artifact") 65))
                      {:exit rc :out ""})
                  :else
                  (let [n (count (filter (fn [l] (str/starts-with? l "unresolved callee ")) (rd/source-lines @cerr)))
                        module (str tmp "/" stem ".wasm")
                        names (str tmp "/" stem ".names")]
                    (run-sha-put! cctx skey module names n)
                    (when (= mode :run) (run-fast-put! cctx abs module names n))
                    (run-cache-emit-unres! ctx n)
                    (run-module-exec ctx file module args capture))))))
          (finally (fs/rm-rf tmp))))))))
(defn- eval-bb-out!
  "`-e`'s printing of a captured run `r` ({:exit :out}) as the bash's $(…) reads it (trailing newlines dropped) and a
   final `nil` line dropped (bb-style); the run's exit code. aot/vs.c's THE -e ENTRY prints a hit's run the same way."
  [ctx r]
  (let [out (loop [o (:out r)] (if (str/ends-with? o "\n") (recur (.slice o 0 (dec (.-length o)))) o))]
    (if (= 0 (:exit r))
      (cond (or (= out "nil") (= out "")) nil
            (str/ends-with? out "\nnil") (b/out! ctx (str (.slice out 0 (- (.-length out) 4)) "\n"))
            :else (b/out! ctx (str out "\n")))
      (when (not= out "") (b/out! ctx (str out "\n"))))
    (:exit r)))

(defn run-eval-file-bb
  "run_eval_file_bb: `-e`'s run of an already-written file — run_program's eval with its output read as the bash's
   $(…) reads it (trailing newlines dropped) and a final `nil` line dropped (bb-style); the run's exit code."
  [ctx file args]
  (eval-bb-out! ctx (run-program ctx file :eval args true)))

(defn- with-scratch
  "Runs (f dir) with a new scratch directory under TMPDIR (`prefix`), removed after."
  [ctx prefix f]
  (let [t (or (fs/temp-dir (b/tmpdir ctx) prefix) (die "no scratch directory" 1))]
    (try (f t) (finally (fs/rm-rf t)))))

(defn clj-map-rc
  "clj_map_rc: a vs-table exit code to cohost's table for a clj-shaped run — 3 4 65 66 75 77 134 fold to 1."
  [rc]
  (if (contains? #{3 4 65 66 75 77 134} rc) 1 rc))

(defn- read-stdin
  "The front's stdin, whole (wasi/fd-read until its end)."
  []
  (loop [acc []] (if-let [b (wasi/fd-read 0 65536)] (recur (conj acc b)) (str/join acc))))

(defn- stage-inits
  "clj_main's staging of the init opts in front of the main: each -e form through eval_source, each -i file's text
   (found where it is, else under the library roots); the text."
  [ctx inits rend]
  (str/join
   (map (fn [[k v]]
          (if (= k :eval)
            (eval-source (str v "\n") rend)
            (cond
              (or (str/ends-with? v ".clj") (str/ends-with? v ".cljc"))
              (die (str "-i " v ": a .clj init file is the sister's code (parity row P27) — refused rather than misread as vs source") 2)
              (fs/file? (b/path ctx v)) (fs/read-text (b/path ctx v))
              (str/starts-with? v "eve/") (die (str "-i: no such file or resource: " v) 2)
              :else (if-let [r (some (fn [r] (when (fs/file? (b/path ctx (str r "/" v))) (str r "/" v))) (c/lib-roots ctx))]
                      (fs/read-text (b/path ctx r))
                      (die (str "-i: no such file or resource: " v) 2)))))
        inits)))

(defn clj-run
  "clj_main's runs: -e inits alone (one program through the eval path, -e's printing), or a script / stdin main-opt
   with its inits staged in front of it (run_program, the program's arguments bound); clj_map_rc's exit code."
  [ctx p]
  (let [rend (or (fs/read-text (str (:vsroot ctx) "/scripts/eval-render.vs")) "")
        inits (:inits p)]
    (clj-map-rc
     (cond
       (= (:verb p) "-M -e")
       (with-scratch ctx "vs-clj-e"
         (fn [t] (fs/write-file (str t "/e.vs") (str/join (map (fn [[_ v]] (str v "\n")) inits)))
           (run-eval-file-bb ctx (str t "/e.vs") [])))
       :else
       (with-scratch ctx "vs-clj"
         (fn [t]
           (let [stdin? (= (:verb p) "-M -")
                 main (if stdin? (str t "/stdin.vs") (:file p))
                 ctx (if stdin? (assoc-in ctx [:env "VS_SOURCE_DIR"] (:pwd ctx)) ctx)]
             (when stdin? (fs/write-file main (read-stdin)))
             (if (empty? inits)
               (:exit (run-program ctx main :run (:args p) false))
               (let [prog (str t "/prog.vs")
                     ctx (if stdin? ctx (assoc-in ctx [:env "VS_SOURCE_DIR"] (fs/cd-pwd (:pwd ctx) (fs/dirname main))))]
                 (fs/write-file prog (str (stage-inits ctx inits rend) (fs/read-text (b/path ctx main))))
                 (:exit (run-program ctx prog :run (:args p) false)))))))))))

;; ── count, detranspile, dwarf ────────────────────────────────────────────────────────────────────────────────────────

(defn count-forms
  "exec_leg count: the builder's `count` of the file, run on the native engine with the file's directory at /; its
   output and exit code relayed."
  [ctx file]
  (b/check-env* ctx)
  (:exit (b/run-module ctx (concat (b/guest-env-args ctx) ["--dir" (str (fs/cd-pwd (:pwd ctx) (fs/dirname file)) "::/")])
                       (b/artifact ctx) ["count" (fs/basename file)] {:in :inherit :out :inherit :err :inherit})))

(defn- tool-run
  "A toolchain program (vs_tool) run with / preopened over absolute paths."
  [ctx tool args opts]
  (b/run-module ctx ["--dir" "/::/"] tool args opts))

(defn detranspile
  "cli_detranspile: the module read back through its source map (toolchain/detranspile.vs): --map / --mappings
   relayed; the source's text when the map embeds it (to -o, else stdout); a module with no embedded text (or --dsl)
   as wasm DSL — wasm2wat's, not ported (exit 69) where wasm2wat is on PATH, the bash's exit 4 where it is not."
  [ctx p]
  (b/check-env* ctx)
  (let [o (:options p)
        mode (cond (:map o) "--map" (:mappings o) "--mappings" (:dsl o) "--dsl" :else nil)
        at (b/path ctx (:file p))
        out (when (:out o) (b/path ctx (:out o)))
        dsl (fn []
              (if (some (fn [d] (fs/file? (b/path ctx (str d "/wasm2wat")))) (fs/colon-fields (env ctx "PATH")))
                (die "detranspile: the wasm DSL reading (wasm2wat, lifted by toolchain/detranspile-wasm.vs in windows) is not ported to the native front — waits on §5a group 4" 69)
                (die (str "detranspile: " at " embeds no source text, and reading it as wasm DSL needs wasm2wat (wabt) on PATH") 4)))]
    (if (= mode "--dsl")
      (dsl)
      (let [tool (or (b/vs-tool ctx "detranspile") (die "the tool toolchain/detranspile.vs did not compile" 1))
            args (vec (concat [at] (when out ["-o" out]) (when mode [mode])))]
        (if mode
          (:exit (tool-run ctx tool args {:in :inherit :out :inherit :err :inherit}))
          (let [tmp (when-not out (str (b/tmpdir ctx) "/vs-detranspile." (fs/unique)))
                r (tool-run ctx tool (if out args [at "-o" tmp]) {:in :inherit :out :capture :err :inherit})
                o (loop [o (or (:out r) "")] (if (str/ends-with? o "\n") (recur (.slice o 0 (dec (.-length o)))) o))]
            (if (= 0 (:exit r))
              (do (if out
                    (when (not= o "") (b/out! ctx (str o "\n")))
                    (do (b/out! ctx (or (fs/read-text tmp) "")) (fs/unlink tmp)))
                  0)
              (do (when tmp (fs/unlink tmp))
                  (if (or (str/includes? o "carries no embedded source map") (str/includes? o "embeds no source text"))
                    (dsl)
                    (do (b/out! ctx (str o "\n")) (:exit r)))))))))))

(defn dwarf
  "cli_dwarf: DWARF derived from the module's source map (toolchain/dwarf.vs), its output and exit code relayed."
  [ctx p]
  (b/check-env* ctx)
  (let [o (:options p)
        tool (or (b/vs-tool ctx "dwarf") (die "the tool toolchain/dwarf.vs did not compile" 1))]
    (:exit (tool-run ctx tool (vec (concat [(b/path ctx (:file p))] (when (:out o) ["-o" (b/path ctx (:out o))])
                                           (when (:comp-dir o) ["--comp-dir" (:comp-dir o)])))
                     {:in :inherit :out :inherit :err :inherit}))))

;; ── src, src! ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- src-program
  "src_program: scripts/<which>.vs compiled once per key into <cache>/vs-src (the program, its chain and Java
   prelude, the builder, the core, this front); its module's path. The first compile says so on stderr."
  [ctx which]
  (let [src (str (:vsroot ctx) "/scripts/" which ".vs")
        _ (when-not (fs/file? (b/path ctx src)) (die (str "src: the program is absent: " src) 3))
        cache (str (b/cache-home ctx) "/vs-src")
        files (concat [src (b/artifact ctx) (b/core ctx)] (c/lib-chain (b/table-ctx ctx) src))
        key (.slice (b/sha256-hex (str "vs-main-src\n" (b/launcher-id ctx) "\n" (str/join (map (fn [f] (str (b/file-sha ctx f) "\n")) files)))) 0 16)
        out (str cache "/" which "-" key ".wasm")]
    (when-not (fs/file? out)
      (fs/mkdirs cache)
      (b/errln! ctx (str "vs src: compiling the " which " program (once per build) ..."))
      (let [tmp (str cache "/" which "-" key "." (fs/unique) ".wasm")
            r (b/compile-file ctx src {:out tmp :quiet true})]
        (when-not (and (= 0 (:exit r)) (fs/file? tmp))
          (b/err! ctx (:log r)) (fs/unlink tmp)
          (die (str "src: the " which " program did not compile (" src ")") 1))
        (fs/unlink (str (.slice tmp 0 (- (.-length tmp) 5)) ".names"))
        (when-not (fs/rename tmp out) (die (str "src: cannot write " out) 1))))
    out))

(defn- src-route
  "src_run's routing of the program's stdout: a line led by 0x1E to stderr (without the byte), every other to stdout,
   each with its newline."
  [ctx text]
  (doseq [l (rd/source-lines text)]
    (if (and (pos? (.-length l)) (= 30 (.charCodeAt l 0)))
      (b/err! ctx (str (.slice l 1 (.-length l)) "\n"))
      (b/out! ctx (str l "\n")))))

(defn- src-run-argv [ctx prog work reg args]
  (vec (concat ["--dir" "/::/" "--env" (str "PWD=" (:pwd ctx)) "--env" (str "VS_SRC_CACHE=" reg) "--env" (str "VS_SRC_WORK=" work)]
               (when-let [v (env ctx "VS_SRC_INDEX_BUDGET")] ["--env" (str "VS_SRC_INDEX_BUDGET=" v)])
               (when-let [v (env ctx "VS_SRC_EVAL_ON_SAVE")] ["--env" (str "VS_SRC_EVAL_ON_SAVE=" v)]))))

(defn- src-run [ctx prog work reg args]
  (let [r (b/run-module ctx (src-run-argv ctx prog work reg args) prog args {:in :inherit :out :capture :err :inherit})]
    (src-route ctx (or (:out r) ""))
    (:exit r)))

(defn- src-index
  "src_index: the files the program listed in <work>/stale indexed in batches of about VS_SRC_INDEX_BUDGET bytes,
   VS_SRC_INDEX_JOBS (default 2) at a time, each a fresh process; true when every batch passed."
  [ctx prog work reg]
  (let [budget (or (when-let [v (env ctx "VS_SRC_INDEX_BUDGET")] (parse-long v)) 1500000)
        jobs (or (when-let [v (env ctx "VS_SRC_INDEX_JOBS")] (parse-long v)) 2)
        stale (remove (fn [l] (= l "")) (rd/source-lines (or (fs/read-text (str work "/stale")) "")))]
    (when (empty? stale) (die "src: the program asked for an index and listed no file" 1))
    (let [batches (reduce (fn [bs f]
                            (let [s (or (fs/size (b/path ctx f)) 0) [cur sz] (peek bs)]
                              (if (and (pos? sz) (> (+ sz s) budget)) (conj bs [[f] s]) (conj (pop bs) [(conj cur f) (+ sz s)]))))
                          [[[] 0]] stale)
          total (reduce + 0 (map (fn [f] (or (fs/size (b/path ctx f)) 0)) stale))]
      (b/errln! ctx (str "vs src: indexing " (count stale) " file(s), " (quot total 1024) " KB, in " (count batches) " batch(es) ..."))
      (doseq [[i [files _]] (map-indexed vector batches)]
        (fs/write-file (str work "/batch." i) (str/join (map (fn [f] (str f "\n")) files))))
      (b/native-build! ctx prog)
      (let [ok (loop [todo (range (count batches)) running #{} ok true]
                 (cond
                   (and (seq todo) (< (count running) jobs))
                   (let [i (first todo)
                         id (h/proc-spawn (vec (concat [(b/aot ctx)] (src-run-argv ctx prog work reg []) [prog "--index-batch" (str work "/batch." i)]))
                                          {:in :null :out :capture :err :inherit})]
                     (recur (rest todo) (conj running id) ok))
                   (seq running)
                   (let [r (h/proc-wait nil)] (src-route ctx (or (:out r) "")) (recur todo (disj running (:id r)) (and ok (= 0 (:exit r)))))
                   :else ok))]
        (fs/unlink (str work "/stale"))
        (doseq [i (range (count batches))] (fs/unlink (str work "/batch." i)))
        ok))))

(defn src
  "cli_src: `vs src` / `vs src!` — the program (src, or src-eval) run with the arguments, an index asked for (exit
   100) made and the command run again, up to three passes; the program's exit code."
  [ctx p]
  (b/check-env* ctx)
  (let [prog (src-program ctx (:program p))
        reg (or (env ctx "VS_SRC_CACHE") (str (b/cache-home ctx) "/vs-src/registry"))]
    (with-scratch ctx "vs-src"
      (fn [work]
        (loop [pass 1]
          (let [rc (src-run ctx prog work reg (cons (:verb p) (:args p)))]
            (if (and (= rc 100) (< pass 3))
              (if (src-index ctx prog work reg) (recur (inc pass)) 1)
              rc)))))))

;; ── execute ──────────────────────────────────────────────────────────────────────────────────────────────────────────

;; ── THE RUN'S WORKERS (the multi-threaded run every program run of `vs` is; see mesh-run) ─────────────────────────
;; The program compiled with THE MESH LINK's threads module beside it (VS_LINK_MESH=1: the link writes
;; <stem>.threads.wasm and its .tcb.json) and run by the native embedder, vs-embed-native (aot/build.c builds it beside
;; the launcher), on one shared memory, a worker a core. wasm-threads/transform.py (Python) is not run: a build whose link
;; writes no threads module is an error. mesh-host-argv's other hosts (the C embedder over wasmtime, node) are the
;; embedders' interfaces for the wasmtime leg and the tests, not a choice the CLI offers.

(defn- embed-dir [ctx] (str (:vsroot ctx) "/term/hosts/c"))

(defn- native-embedder
  "vs-embed-native, beside the native launcher (aot/build.c builds both)."
  [ctx]
  (str (fs/dirname (b/aot ctx)) "/vs-embed-native"))

(defn mesh-host-argv
  "cli_mesh's host run: the threads module `threads` (the mesh link's) on `workers` workers, the program's `args` after
   `--`. embed (the default) is the native embedder, vs-embed-native mesh (spike/chicory-selfhost/aot: vs-embed mesh's
   protocol over the module's native object); wasmtime is the C embedder over wasmtime's C library, term/hosts/c/vs-embed
   mesh (the bash's embed host; the Python host vs-mesh that named it is retired); node is wasm-threads/mesh.mjs."
  [ctx host threads workers args]
  (let [tail (if (seq args) (into ["--"] args) [])
        w (str workers)]
    (case host
      "node" (into ["node" (str (:vsroot ctx) "/wasm-threads/mesh.mjs") threads "--workers" w] tail)
      "wasmtime" (into [(str (embed-dir ctx) "/vs-embed") "mesh" threads "--workers" w] tail)
      (into [(native-embedder ctx) "mesh" threads "--workers" w] tail))))

(defn embed-build!
  "term/hosts/c/build --if-stale: true when vs-embed exists and no source beside it (a .c file, `build`) is newer, else
   when it is built now — cc against the wasmtime C API (WASMTIME_C_API, else ~/.cache/vs-hosts/wasmtime-v45.0.1-x86_64-
   linux-c-api), written beside and renamed into place, `built …` on stderr as the bash's build says it. false, the
   reason on stderr, when it cannot be."
  [ctx]
  (let [d (embed-dir ctx) e (str d "/vs-embed")
        et (fs/mtime e)
        srcs (filter (fn [n] (or (= n "build") (str/ends-with? n ".c"))) (or (fs/list-names d) []))
        stale (or (nil? et) (not (fs/file? e)) (some (fn [n] (let [t (fs/mtime (str d "/" n))] (and t (> t et)))) srcs))]
    (if-not stale
      true
      (let [api (or (env ctx "WASMTIME_C_API") (str (env ctx "HOME") "/.cache/vs-hosts/wasmtime-v45.0.1-x86_64-linux-c-api"))
            lib (str api "/lib/libwasmtime.a")]
        (if-not (fs/file? lib)
          (do (b/errln! ctx (str "vs: the wasmtime C API is absent (" lib "): term/hosts/c/build fetches its release once; the native front does not"))
              false)
          (let [tmp (str e "." (fs/unique))
                r (h/proc-run ["cc" "-O2" "-Wall" "-Wextra" "-Wno-unused-parameter" (str "-I" api "/include") "-o" tmp
                               (str d "/vs-embed.c") (str d "/bench.c") (str d "/mesh.c") lib "-lpthread" "-ldl" "-lm"]
                              {:in :null :out :capture :err :capture})]
            (b/err! ctx (str (:out r) (:err r)))
            (if (and (= 0 (:exit r)) (fs/rename tmp e))
              (do (b/errln! ctx (str "built " e " against " api " (" (.slice (b/file-sha ctx lib) 0 16) " libwasmtime.a)")) true)
              (do (fs/unlink tmp) false))))))))

(defn trap-frames
  "trap_frames: when the stderr text `err` holds a wasm backtrace and the module `m` its map, the frames read through
   it (toolchain/detranspile.vs --trace) on stderr; otherwise nothing. Never fails."
  [ctx m err-file names]
  (when (and (str/includes? (or (fs/read-text err-file) "") "wasm backtrace")
             (str/includes? (or (fs/read-text m) "") "sourceMappingURL"))
    (when-let [tool (b/vs-tool ctx "detranspile")]
      (let [r (b/run-module ctx ["--dir" "/::/"] tool
                            (concat [m "--trace" err-file] (when (and names (fs/file? names)) ["--names" names]))
                            {:in :null :out :capture :err :null})
            out (str/trimr (or (:out r) ""))]
        (when (and (= 0 (:exit r)) (not= out ""))
          (b/err! ctx (str "vs: the trap's frames in the source:\n"
                           (str/join (map (fn [l] (str "  " l "\n")) (rd/source-lines out))))))))))

(defn- run-teeing
  "Runs `argv` with stdin and stdout the front's and its stderr streamed to the front's stderr as it comes and kept in
   `err-file` (the bash's `2> >(tee <file> >&2)`); its exit code."
  [ctx argv env-over err-file]
  (let [ph (h/proc-open argv {:in :inherit :out :inherit :err :pipe :env env-over})]
    (fs/write-file err-file "")
    (loop []
      (when-let [chunk (h/net-read (:err ph) 65536 :text)]
        (b/err! ctx chunk) (fs/append-file err-file chunk) (recur)))
    (h/net-close (:err ph))
    (:exit (h/proc-wait (:id ph)))))

(defn- run-mesh-cache-on? [ctx]
  (and (run-cache-on? ctx) (not= "0" (env ctx "VS_MESH_RUN_CACHE"))))

(defn run-mesh-hit [ctx abs mlink host]
  (when (and (run-mesh-cache-on? ctx) (= mlink "1"))
    (let [d (str (b/cache-home ctx) "/vs/run-mesh/" (run-cache-key ctx abs))
          tw (str d "/prog.threads.wasm")]
      (when (and (fs/file? tw)
                 (fs/file? (str tw ".tcb.json"))
                 (when-let [sw (fs/read-text (str d "/switches"))]
                   (run-switches-match? ctx sw (str " mesh-link=" mlink " host=" host)))
                 (run-stats-hit? d))
        {:tw tw :tn (str d "/prog.threads.names")}))))

(defn run-mesh-put! [ctx abs mlink host tw tn]
  (when (and (run-mesh-cache-on? ctx) (= mlink "1") (fs/file? tw) (fs/file? (str tw ".tcb.json")))
    (let [root (str (b/cache-home ctx) "/vs/run-mesh")
          k (run-cache-key ctx abs)
          tmp (str root "/.tmp." k "." (fs/unique))
          dst (str root "/" k)
          [ps ss] (run-paths-stats ctx abs)
          sw (run-switches-current ctx abs (str " mesh-link=" mlink " host=" host))]
      (fs/rm-rf tmp)
      (when (and (fs/mkdirs tmp)
                 (fs/copy-file tw (str tmp "/prog.threads.wasm"))
                 (fs/copy-file (str tw ".tcb.json") (str tmp "/prog.threads.wasm.tcb.json"))
                 (or (not (fs/file? tn)) (fs/copy-file tn (str tmp "/prog.threads.names")))
                 (fs/write-file (str tmp "/paths") (str (str/join "\n" ps) "\n"))
                 (fs/write-file (str tmp "/stats") (str (str/join "\n" ss) "\n"))
                 (fs/write-file (str tmp "/switches") sw))
        (fs/rm-rf dst)
        (when-not (fs/rename tmp dst) (fs/rm-rf tmp))
        (trim-cache-dir! root)))))

;; THE -e ENTRY (John 1:58 PM ET, 2026-11-30: "We're doing something wrong there. That should be ms. We're not caching our
;; compilation correctly"): `vs -e '<form>'` is cached by what it compiles — the form, the tree, the working directory —
;; in <cache>/vs/run-e/<key>, key the SHA-256 of `vs-e-v1\n<vsroot>\n<pwd>\n<form>`. The entry holds the threads module
;; (prog.threads.wasm, its .tcb.json, its .names), `paths` and `stats` (the builder, the core and its index, the loader,
;; this front, the form's library chain, scripts/eval-render.vs: each file's stat signature, the run cache's rule),
;; `env` (every switch the compile reads, NAME=VALUE a line) and `embedder` (the native embedder it runs on). It stands
;; while all of those do; aot/vs.c reads the same entry and runs a hit before this front boots. MEASURED before
;; (2026-11-30 2:08 PM ET, 6aff6fd6b5, load 50-61 on 8 cores): every warm `vs -e '(+ 1 2 3)'` took 615-743 ms, its run
;; cache never hit — run-mesh's key was the scratch copy's path (/tmp/vs-eval.<unique>/e.vs) and its switches named the
;; scratch VS_SOURCE_DIR — so each run composed and keyed the compile (the compile cache hit), copied the 3 MB threads
;; module out of it and wrote another run-mesh entry that no run would read.
(def ^:private run-e-env-keys
  (vec (distinct (concat b/guest-switches run-cache-env-keys
                         ["VS_CLJ_ROOTS" "VS_GIT_ROOTS" "VS_CLJS_ROOTS" "VS_EVE_ROOT" "VS_EVE_STREAM_SESSION"
                          "VS_CLI_COMPILE" "VS_CLI_HOST" "VS_AOT" "VS_LINK_MESH" "VS_COMPILE_VALIDATE"]))))

(defn- run-e-env-text
  "THE -e ENTRY's `env`: NAME=VALUE a line for every switch its compile reads (an unset one empty); nil when a value
   holds a newline (that entry is not kept)."
  [ctx]
  (let [vs (map (fn [n] [n (or (env ctx n) "")]) run-e-env-keys)]
    (when-not (some (fn [[_ v]] (str/includes? v "\n")) vs)
      (str/join (map (fn [[n v]] (str n "=" v "\n")) vs)))))

(defn- run-e-slot
  "THE -e ENTRY's place for `form` under ctx: {:dir :env}, or nil when the run cache is off or the switches cannot be kept."
  [ctx form]
  (when (run-mesh-cache-on? ctx)
    (when-let [et (run-e-env-text ctx)]
      {:dir (str (b/cache-home ctx) "/vs/run-e/"
                 (b/sha256-hex (str "vs-e-v1\n" (:vsroot ctx) "\n" (:pwd ctx) "\n" form)))
       :env et})))

(defn- run-e-hit [ctx slot]
  (let [d (:dir slot) tw (str d "/prog.threads.wasm")]
    (when (and (fs/file? tw)
               (fs/file? (str tw ".tcb.json"))
               (= (fs/read-text (str d "/embedder")) (native-embedder ctx))
               (= (fs/read-text (str d "/env")) (:env slot))
               (run-stats-hit? d))
      {:tw tw :tn (str d "/prog.threads.names")})))

(defn- run-e-put!
  "THE -e ENTRY kept: the threads module `tw` (`tn` its names) of the scratch program `abs` — its paths the run cache's
   for it with `abs` itself left out (the key names the form) and scripts/eval-render.vs put in (it wraps the form).
   Not kept for a program THE SESSION compiles (its image is no file a stat can follow)."
  [ctx slot abs tw tn]
  (when (and slot (fs/file? tw) (fs/file? (str tw ".tcb.json")) (not (b/session-route? ctx abs)))
    (let [root (str (b/cache-home ctx) "/vs/run-e")
          dst (:dir slot)
          tmp (str dst ".tmp." (fs/unique))
          [ps ss] (run-paths-stats ctx abs)
          er (str (:vsroot ctx) "/scripts/eval-render.vs")
          kept (concat (remove (fn [[p _]] (= p abs)) (map vector ps ss)) [[er (or (fs/stat-sig er) "-")]])]
      (fs/rm-rf tmp)
      (when (and (fs/mkdirs tmp)
                 (fs/copy-file tw (str tmp "/prog.threads.wasm"))
                 (fs/copy-file (str tw ".tcb.json") (str tmp "/prog.threads.wasm.tcb.json"))
                 (or (not (fs/file? tn)) (fs/copy-file tn (str tmp "/prog.threads.names")))
                 (fs/write-file (str tmp "/paths") (str (str/join "\n" (map first kept)) "\n"))
                 (fs/write-file (str tmp "/stats") (str (str/join "\n" (map second kept)) "\n"))
                 (fs/write-file (str tmp "/embedder") (native-embedder ctx))
                 (fs/write-file (str tmp "/env") (:env slot)))
        (fs/rm-rf dst)
        (when-not (fs/rename tmp dst) (fs/rm-rf tmp))
        (trim-cache-dir! root)))))

(defn- mesh-exec
  "The threads module `tw` run by the native embedder on `workers` workers over one shared memory, the working directory
   preopened at / (the run contract every `vs` run keeps). With `capture` its stdout is read ({:exit :out}, `-e`'s
   reading); else stdout is the front's and stderr is streamed and kept, so a trap's frames are read through the threads
   module's map. {:exit :out}."
  [ctx tw tn workers args capture]
  (let [argv (mesh-host-argv ctx "embed" tw workers args)
        envo {"VS_MESH_PREOPEN" (:pwd ctx)}]
    (if capture
      (let [r (h/proc-run argv {:in :inherit :out :capture :err :inherit :env envo})]
        {:exit (:exit r) :out (or (:out r) "")})
      (let [ef (str (b/tmpdir ctx) "/vs-run-err." (fs/unique))]
        (try
          (let [rc (run-teeing ctx argv envo ef)]
            (when (not= rc 0) (trap-frames ctx tw ef tn))
            {:exit rc :out ""})
          (finally (fs/unlink ef)))))))

(defn run-workers
  "The run's thread count: a thread a core — the online CPUs (`getconf _NPROCESSORS_ONLN`), else 1 — capped by
   VS_MAX_THREADS (`--max-threads N` sets it). A count of 1 is a one-core run (a cap of 1, or a one-CPU machine) — never
   a fallback. There is no worker count to give (operator 2026-11-30: \"In Clojure/Java we don't specify thread count;
   it's implied\"): VS_WORKERS is refused, naming the cap."
  [ctx]
  (when-let [w (env ctx "VS_WORKERS")]
    (die (str "VS_WORKERS (" w ") is gone: a run takes a thread a core; cap the threads with VS_MAX_THREADS=N (or --max-threads N)") 2))
  (let [c (or (let [r (h/proc-run ["getconf" "_NPROCESSORS_ONLN"] {:out :capture :err :null :in :null})]
                (when (= 0 (:exit r)) (str/trim (or (:out r) ""))))
              "1")
        c (if (and (re-matches #"[0-9]+" c) (pos? (parse-long c))) (parse-long c) 1)
        m (env ctx "VS_MAX_THREADS")]
    (when (and m (not (and (re-matches #"[0-9]+" m) (pos? (parse-long m)))))
      (die (str "VS_MAX_THREADS is a count >= 1, not '" m "'") 2))
    (if m (min c (parse-long m)) c)))

;; EVERY RUN IS MULTI-THREADED (operator, 2026-11-22: "Nobody wants a single threaded thing that for multi threaded
;; requires `clj mesh`"; 2026-11-27: "There's just no such thing as a \"mesh\" verb in clojure world. Nor a \"make it
;; better than single threaded\" verb."). `vs run`, `vs <file>`, `vs eval`, `-e` and the clj grammar's runs all come
;; here (run-program): the program compiled with THE MESH LINK's threads module and run on the workers over one shared
;; memory. There is no mesh verb and no one-thread fallback: a program the build cannot give a threads module is an
;; error naming why. MEASURED before (2026-11-27): the fallback ("… running on one thread", one stderr line) hid the
;; native loader's missing fd_pwrite from C7's flip on — every native `vs run` ran on one thread for days, and THE
;; REFUSAL KEPT cached that answer so a warm run reached it faster.
(defn mesh-run
  "The program `file` compiled with THE MESH LINK's threads module (the run cache's entry reused when it stands), then
   run on `workers` workers with `args`; {:exit :out}. Dies when the program cannot be given its threads module."
  [ctx file workers args capture]
  (let [no-mt (fn [why] (die (str "vs: cannot run " file " multi-threaded: " why) 70))]
    (when-not (fs/file? (native-embedder ctx))
      (no-mt (str "the native embedder is absent (" (native-embedder ctx) "): spike/chicory-selfhost/aot/out/build")))
    (let [abs (fs/abs-file (:pwd ctx) file)
          base (fs/basename file)
          stem (if (str/ends-with? base ".vs") (.slice base 0 (- (.-length base) 3)) base)]
      ;; THE -e ENTRY (:run-e, eval-form-run): a scratch program has no standing run-mesh entry (its path is new each run)
      (if-let [hit (when-not (:run-e ctx) (run-mesh-hit ctx abs "1" "embed"))]
        (mesh-exec ctx (:tw hit) (:tn hit) workers args capture)
        (with-scratch ctx "vs-run"
          (fn [t]
            (let [cctx (-> ctx (assoc-in [:env "VS_LINK_MESH"] "1") (assoc-in [:env "VS_SOURCEMAP_SOURCE"] base))
                  c (b/compile-file cctx file {:out (str t "/" stem ".wasm") :quiet true})
                  tw (str t "/" stem ".threads.wasm")
                  tn (str t "/" stem ".threads.names")]
              (cond
                (not= 0 (:exit c)) (do (b/err! ctx (:log c)) {:exit (:exit c) :out ""})
                (not (and (pos? (or (fs/size tw) 0)) (pos? (or (fs/size (str tw ".tcb.json")) 0))))
                (do (b/err! ctx (:log c))
                    (no-mt "the build's mesh link wrote no threads module (its stderr above) — a defect, not a mode"))
                :else
                (do (if (:run-e ctx) (run-e-put! ctx (:run-e ctx) abs tw tn) (run-mesh-put! ctx abs "1" "embed" tw tn))
                    (mesh-exec ctx tw tn workers args capture))))))))))

;; ── vs edit / vs inspect / hosts (cli_edit, edit_program, edit_page, serve_program, inspect_program, cli_inspect) ────
;; edit_compile caches each compiled UI/host program once per key in <cache>/vs-edit. For `inspect`, inspect-program
;; compiles inspect/dashboard.vs (over THE SERVED STREAM) and inspect-run launches inspect/launch.vs natively (no python3);
;; eve's network itself is bb's (`bb net:local`), started by the host. For `edit`, edit-run launches vs-term, or serve.vs
;; on vs-aot --host (`--browser` / `--dom`).

(defn edit-compile
  "edit_compile: the program `src` compiled once per key into <cache>/vs-edit as <stem>-<key>.wasm (its .names beside)
   — the key the SHA-256 of the program, the builder, the core, the running front (VS_FRONT: the bash keyed on its own
   script), the sources lib_chain composes in front of it and any `extra-texts` (e.g. Veil's composed prelude) —
   `say` on stderr while it compiles; its path. A program that does not compile: its compile output on stderr, then
   `what` named, exit 1."
  ([ctx src stem say what] (edit-compile ctx src stem say what nil))
  ([ctx src stem say what extra-texts]
   (let [cache (str (b/cache-home ctx) "/vs-edit")
         files (concat [src (b/artifact ctx) (b/core ctx)] (when-let [f (env ctx "VS_FRONT")] [f]) (c/lib-chain ctx src))
         key (.slice (b/sha256-hex
                      (str (str/join (map (fn [f] (str (or (b/file-sha ctx f) "-") "\n")) files))
                           (when (seq extra-texts)
                             (str "extra\n" (str/join (map (fn [t] (str (b/sha256-hex (or t "")) "\n")) extra-texts))))))
                     0 16)
         out (str cache "/" stem "-" key ".wasm")]
     (if (and (fs/size out) (pos? (fs/size out)))
       out
       (do (fs/mkdirs cache)
           (b/errln! ctx (str say " (once per build) ..."))
           ;; THE NATIVE WARM-UP first (build.vs warm-natives!): the builder's, the core's and its variants' objects and
           ;; the source map's tool, each a cache hit once built. MEASURED before (2026-11-26 7:40 AM ET, the CP25 pair
           ;; fresh on this box): `vs inspect`'s first compile built the new builder's native object (~266 MB of C) and
           ;; the core+lib variant inside its compile, and the run's 300 s bound expired before the dashboard compiled
           (b/warm-natives! ctx)
           (let [tmp (str cache "/" stem "-" key "." (fs/unique) ".wasm")
                 tn (str (.slice tmp 0 (- (.-length tmp) 5)) ".names")
                 r (b/compile-file ctx src {:out tmp :quiet true})]
             (if (and (= 0 (:exit r)) (fs/file? tmp))
               (do (fs/rename tmp out)
                   (when (fs/file? tn) (fs/rename tn (str (.slice out 0 (- (.-length out) 5)) ".names")))
                   out)
               (do (b/err! ctx (:log r)) (fs/unlink tmp) (fs/unlink tn) (die what 1)))))))))

(defn edit-host-argv
  "cli_edit's exec: `vs edit`'s host. `edit` is the compiled program (the editor's .wasm — its debug copy
   <stem>.debug.wasm under --debug, whose names are <stem>.names — or, under --dom, Veil's page), `serve` the browser
   host's server (serve.vs compiled; --browser and --dom), `file` the edited file's absolute path, `options` the
   parsed options."
  [ctx {:keys [edit serve file options]}]
  (let [port (or (:port options) "0")
        open (if (:no-open options) [] ["--open"])
        served [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" serve
                (str (:vsroot ctx) "/term/hosts/browser") edit port]
        names (str (if (str/ends-with? edit ".debug.wasm")
                     (.slice edit 0 (- (.-length edit) (.-length ".debug.wasm")))
                     (.slice edit 0 (- (.-length edit) (.-length ".wasm"))))
                   ".names")]
    (cond
      (:dom options) (into served (concat ["--project" file "--css" (str (:vsroot ctx) "/veil/src/veil/app/veil.css")] open))
      (:browser options) (into served (concat ["--file" file] open))
      :else [(str (:vsroot ctx) "/spike/chicory-selfhost/aot/out/vs-term")
             "--names" names "--dir" (str (fs/dirname file) "::/") edit (fs/basename file)])))

(defn repl-host-argv
  "launch_repl's exec: the REPL's host (repl/host.vs compiled: `host`) on vs-aot with the bridge and the terminal on,
   over the engine (repl/repl.vs compiled, or VS_REPL_ENGINE: `engine`), VS's library sources its classpath's tail."
  [ctx host engine]
  [(b/aot ctx) "--host" "--term" "--inherit-env" "--dir" "/::/" host (b/aot ctx)
   (str (:vsroot ctx) "/src") "--engine" engine])

(defn edit-program
  "edit_program: veil/edit.vs linked once per key into <cache>/vs-edit; with `debug?` true, its .names attached as
   <stem>.debug.wasm. Its path."
  [ctx debug?]
  (let [src (str (:vsroot ctx) "/veil/edit.vs")]
    (when-not (fs/file? src)
      (die (str "edit: the editor's program is absent: " src) 3))
    (let [out (edit-compile ctx src "edit" "vs edit: compiling the editor"
                            (str "edit: the editor did not compile (" src ")"))]
      (if debug?
        (let [stem (.slice out 0 (- (.-length out) 5))
              dbg (str stem ".debug.wasm")
              names (str stem ".names")]
          (when-not (fs/file? dbg)
            (when-not (fs/file? names)
              (die (str "edit --debug: the editor's names are absent (" names ")") 1))
            (b/errln! ctx "vs edit: attaching the editor's names (once per build) ...")
            (b/attach-names ctx "edit --debug" out names dbg))
          dbg)
        out))))

(defn edit-page
  "edit_page: THE VEIL PAGE (veil/src/veil/app/page.vs over the CLJS shims) linked once per key into <cache>/vs-edit;
   its path."
  [ctx]
  (let [veil-src (str (:vsroot ctx) "/veil/src")
        src (str veil-src "/veil/app/page.vs")]
    (when-not (fs/file? src)
      (die (str "edit: Veil's page is absent: " src " (`vs edit --browser` serves the text editor)") 3))
    (let [cur (env ctx "VS_CLJS_ROOTS")
          ctx2 (assoc-in ctx [:env "VS_CLJS_ROOTS"] (if cur (str veil-src ":" cur) veil-src))
          comp (b/compose ctx2 src false)]
      (edit-compile ctx2 src "veil-page" "vs edit: compiling the editor"
                    (str "edit: the editor did not compile (" src ")")
                    [(:pre-text comp)]))))

(defn serve-program
  "serve_program: the browser host's server (term/hosts/browser/serve.vs) linked once per key into <cache>/vs-edit;
   its path."
  [ctx]
  (let [src (str (:vsroot ctx) "/term/hosts/browser/serve.vs")]
    (when-not (fs/file? src)
      (die (str "edit: the browser host's server is absent: " src) 3))
    (edit-compile ctx src "serve" "vs edit: compiling the browser host's server"
                  (str "edit: the editor did not compile (" src ")"))))

(defn edit-run
  "cli_edit: check env and native hosts (`vs-term`, `vs-aot`), compile the editor (or Veil's page under `--dom`)
   and serve.vs (`--browser` / `--dom`), then run the host with stdio inherited; its exit code."
  [ctx file options]
  (let [root (:vsroot ctx)
        nterm (str root "/spike/chicory-selfhost/aot/out/vs-term")
        naot (b/aot ctx)
        abs (fs/abs-file (:pwd ctx) file)]
    (b/check-env* ctx)
    (when-not (and (fs/file? nterm) (fs/file? naot))
      (die (str "edit: the native hosts are not built (" nterm ", " naot "): cc -o "
                root "/spike/chicory-selfhost/aot/out/build " root "/spike/chicory-selfhost/aot/build.c && "
                root "/spike/chicory-selfhost/aot/out/build") 4))
    (let [argv (cond
                 (:dom options)
                 (let [wasm (edit-page ctx)
                       _ (b/errln! ctx "vs edit --dom: Veil's page runs out of memory within a few dozen keystrokes on a real file — measured 2026-10-13: the 40th on the 141-line veil/src/veil/app/page.vs, none in the 80 tried on a 5-line file (a compiled program has no collector: vs/term/SCOPE-DECISIONS.md, decision 9); Ctrl+S saves, and what is unsaved is lost then")
                       srv (serve-program ctx)]
                   (edit-host-argv ctx {:edit wasm :serve srv :file abs :options options}))
                 (:browser options)
                 (let [wasm (edit-program ctx (:debug options))
                       srv (serve-program ctx)]
                   (edit-host-argv ctx {:edit wasm :serve srv :file abs :options options}))
                 :else
                 (let [wasm (edit-program ctx (:debug options))]
                   (edit-host-argv ctx {:edit wasm :file abs :options options})))]
      (:exit (h/proc-run argv {:in :inherit :out :inherit :err :inherit})))))

(defn inspect-program
  "inspect_program: the dashboard (inspect/dashboard.vs) linked, once per key, into the edit cache; its path."
  [ctx]
  (let [src (str (:vsroot ctx) "/inspect/dashboard.vs")]
    (when-not (fs/file? src)
      (die (str "inspect: the dashboard's program is absent: " src) 3))
    ;; the dashboard composes the vendored eve: THE SERVED STREAM serves it (build.vs eve-stream-decide) — eve's records,
    ;; not its sources. MEASURED before: with the stream off (this line's VS_EVE_STREAM=0, when the native front refused
    ;; eve programs) all of eve's sources compiled in THE SESSION, past a 300 s bound (2026-11-26 8:15 AM ET)
    (edit-compile ctx src "inspect" "vs inspect: compiling the dashboard"
                  (str "edit: the editor did not compile (" src ")"))))

(defn- inspect-broker
  "the atom broker program the simulator runs (atom.broker's broker/main.vs — the same program as on Cloudflare):
   VS_INSPECT_BROKER, else the atom.broker checkout beside <vsroot>; [main.vs its-source-root] or nil"
  [ctx]
  (let [m (or (env ctx "VS_INSPECT_BROKER")
              (str (fs/dirname (:vsroot ctx)) "/atom.broker/atom-broker/services/atom-broker/src/broker/main.vs"))]
    (when (fs/file? m) [m (fs/dirname (fs/dirname m))])))

(defn inspect-run
  "cli_inspect: `vs inspect` — the SIMULATOR (INSPECT-SIMULATOR-PLAN U6, John 2026-11-26: \"vs inspect is a simulator
   launcher … pure vs … an atom broker, a blob broker, and one or more runtimes hosting threads\"; no bb, no Python):
   check env; compile the dashboard, its host (inspect/launch.vs) and the simulator's programs — inspect/cf_sim.vs (the
   Cloudflare side: Worker and Durable Objects), inspect/blob_broker.vs (the object store), inspect/thread_runtime.vs
   (a thread runtime), and atom.broker's broker program (inspect-broker) with its source root on the library roots —
   each once per key (edit-compile); then the host on the native launcher with the bridge on, `/` preopened:
   <vsroot> <dashboard.wasm> <port> [--open], the simulator's programs in its environment (VS_INSPECT_CF_SIM,
   VS_INSPECT_BLOB, VS_INSPECT_THREAD, VS_INSPECT_BROKER_WASM, VS_AOT) and VS_BIN the native `vs` unless set; the host's
   exit code."
  [ctx options]
  (let [root (:vsroot ctx)
        dash (str root "/inspect/dashboard.vs")
        hsrc (str root "/inspect/launch.vs")
        sim (fn [n] (str root "/inspect/" n ".vs"))
        brk (inspect-broker ctx)]
    (b/check-env* ctx)
    (cond
      (not (fs/file? dash)) (die (str "inspect: the dashboard's program is absent: " dash) 3)
      (not (fs/file? hsrc)) (die (str "inspect: the dashboard's host is absent: " hsrc) 3)
      (nil? brk) (die (str "inspect: the atom broker's program is absent — set VS_INSPECT_BROKER to atom.broker's "
                           "atom-broker/services/atom-broker/src/broker/main.vs") 3)
      :else
      (let [wasm (inspect-program ctx)
            host (edit-compile ctx hsrc "inspect-host" "vs inspect: compiling the dashboard's host"
                               (str "inspect: the dashboard's host did not compile (" hsrc ")"))
            prog (fn [n say] (edit-compile ctx (sim n) (str "inspect-" n) say
                                           (str "inspect: the simulator's " n " did not compile (" (sim n) ")")))
            cf (prog "cf_sim" "vs inspect: compiling the simulator's Cloudflare side")
            blob (prog "blob_broker" "vs inspect: compiling the simulator's blob broker")
            thr (prog "thread_runtime" "vs inspect: compiling the simulator's thread runtime")
            bw (edit-compile (c/with-env ctx "VS_LIB_ROOTS" (second brk)) (first brk) "inspect-broker"
                             "vs inspect: compiling the atom broker"
                             (str "inspect: the atom broker did not compile (" (first brk) ")"))
            argv (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" host root wasm (or (:port options) "0")]
                       (if (:no-open options) [] ["--open"]))]
        (:exit (h/proc-run argv {:in :inherit :out :inherit :err :inherit
                                 :env {"VS_BIN" (or (env ctx "VS_BIN") (str (fs/dirname (b/aot ctx)) "/vs"))
                                       "VS_AOT" (b/aot ctx)
                                       "VS_INSPECT_CF_SIM" cf "VS_INSPECT_BLOB" blob "VS_INSPECT_THREAD" thr
                                       "VS_INSPECT_BROKER_WASM" bw}}))))))

(defn repl-run
  "launch_repl: compile repl/host.vs and repl/repl.vs (or VS_REPL_ENGINE) into <cache>/vs-edit and exec the REPL host
   (repl-host-argv) on vs-aot --host --term; its exit code."
  [ctx]
  (let [root (:vsroot ctx)
        hsrc (str root "/repl/host.vs")
        eng-env (env ctx "VS_REPL_ENGINE")
        esrc (or eng-env (str root "/repl/repl.vs"))]
    (b/check-env* ctx)
    (when-not (fs/file? hsrc)
      (die (str "repl: the REPL's host is absent: " hsrc) 3))
    (let [engine (if (and eng-env (str/ends-with? eng-env ".wasm") (fs/file? (b/path ctx eng-env)))
                   (b/path ctx eng-env)
                   (do (when-not (fs/file? esrc)
                         (die (str "repl: the REPL's engine is absent: " esrc) 3))
                       (edit-compile ctx esrc "repl" "vs: compiling the REPL's engine"
                                     (str "repl: the engine did not compile (" esrc ")"))))
          host (edit-compile ctx hsrc "repl-host" "vs: compiling the REPL's host"
                             (str "repl: the host did not compile (" hsrc ")"))]
      (:exit (h/proc-run (repl-host-argv ctx host engine) {:in :inherit :out :inherit :err :inherit})))))

(defn build-run
  "`vs build` — THE BUILD in the language (BUILD-CUTOVER §5c; the landing lane's cutover, 2026-11-27): toolchain/vs-build.vs
   compiled once per key (edit-compile), then run on the native launcher with the bridge on and `/` preopened — the build
   spawns its sessions, the kernel census and the link through vs.host's proc family, which `vs run` does not serve. Its
   words: `vs build [--plan] [--jobs N] [--link <work>] [--land <work> <commit>] [--kernel] [--tests <names>]` runs
   `vs-build build <vsroot> …` over this tree; `vs build <verb> …` for another of vs-build.vs's verbs (mint, eve-mint, plan,
   plan2, probes, tasks) passes its words as written. The build's exit code."
  [ctx args]
  (let [root (:vsroot ctx)
        src (str root "/toolchain/vs-build.vs")]
    (b/check-env* ctx)
    (if (not (fs/file? src))
      (die (str "build: the build's program is absent: " src) 3)
      (let [wasm (edit-compile ctx src "vs-build" "vs: compiling the build (toolchain/vs-build.vs)"
                               (str "build: the build did not compile (" src ")"))
            words (vec args)
            words (if (or (empty? words) (str/starts-with? (first words) "-"))
                    (into ["build" root] words)
                    words)]
        ;; VS_HOST_CMD: the build spawns its own sessions (session-start, the eve mint's) on the native launcher; it is
        ;; named by path here, so a box whose PATH lacks spike/chicory-selfhost/aot/out builds as well (MEASURED before,
        ;; 2026-11-27: `proc: vs-aot: No such file or directory` at the harvest's spawn)
        (:exit (h/proc-run (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" wasm] words)
                           {:in :inherit :out :inherit :err :inherit
                            :env {"VS_HOST_CMD" (str (b/aot ctx) " --host --inherit-env --dir /::/")}}))))))

(defn dist-run
  "`vs dist static|dynamic|jvm <app> -o <out>` — THE DISTRIBUTION SHAPES (docs/release/DISTRIBUTION.md, R4):
   toolchain/dist.vs compiled once (vs-tool), then run on the native launcher with the bridge on and `/` preopened —
   it spawns the compile, vs-aot and cc through vs.host's proc family, which `vs run` does not serve. Its first word
   the tree, then the words as written. The tool's exit code."
  [ctx args]
  (b/check-env* ctx)
  (let [tool (or (b/vs-tool ctx "dist") (die "dist: the tool toolchain/dist.vs did not compile" 1))]
    (:exit (h/proc-run (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" tool (:vsroot ctx)] args)
                       {:in :inherit :out :inherit :err :inherit}))))

(defn- with-max-threads
  "ctx with VS_MAX_THREADS the parsed `--max-threads N` when one was given"
  [ctx m]
  (if m (assoc-in ctx [:env "VS_MAX_THREADS"] m) ctx))

(defn- eval-form-run
  "cli_eval_form's run: `vs -e '<form>'` — THE -e ENTRY's threads module run when it stands (no compose, no compile
   key, no copy), else the form written to a scratch e.vs and run as run_eval_file_bb runs it, the entry kept after its
   compile (mesh-run). On a one-core run (`VS_MAX_THREADS=1`, or one CPU) the form runs as before, unkept here. The run's exit code."
  [ctx p]
  (let [tctx (b/table-ctx ctx)
        _ (b/check-env* tctx)
        workers (run-workers tctx)
        slot (when (> workers 1) (run-e-slot tctx (:form p)))
        hit (when slot (run-e-hit tctx slot))]
    (if hit
      (eval-bb-out! ctx (mesh-exec tctx (:tw hit) (:tn hit) workers (:args p) true))
      (with-scratch ctx "vs-e"
        (fn [t] (fs/write-file (str t "/e.vs") (str (:form p) "\n"))
          (run-eval-file-bb (cond-> ctx slot (assoc :run-e slot)) (str t "/e.vs") (:args p)))))))

(defn execute
  "The work of a verb vs.main parsed (its plan's :do): compile, run, eval, -e, count, the clj grammar's runs,
   detranspile, dwarf, src; the exit code. A die anywhere below ends it with its message on stderr."
  [ctx p]
  (try
    (case (:do p)
      :print-sources (do (b/out! ctx (b/print-sources ctx (:file p))) 0)
      :compile (:exit (b/compile-file ctx (:file p) (assoc (:options p) :out (:out (:options p)))))
      :run (:exit (run-program (with-max-threads ctx (:max-threads p)) (:file p) :run (:args p) false))
      :repl (repl-run ctx)
      :edit (edit-run ctx (:file p) (:options p))
      :inspect (inspect-run ctx (:options p))
      :build (build-run ctx (:args p))
      :dist (dist-run ctx (:args p))
      :eval (:exit (run-program (with-max-threads ctx (:max-threads p)) (:file p) :eval (:args p) false))
      :eval-form (eval-form-run ctx p)
      :count (count-forms ctx (:file p))
      :clj (clj-run ctx p)
      :detranspile (detranspile ctx p)
      :dwarf (dwarf ctx p)
      :src (src ctx p)
      :test (t/test-mode ctx p)
      :test-one (let [[f res dir tmo core] (:args p)]
                  (t/test-one-to (b/table-ctx ctx) f res dir (parse-long tmo) (= core "1")))
      :compile-windowed (let [ctx (b/table-ctx ctx)]
                          (when (and (:single p) (not (b/core-usable? ctx)))
                            (die (str "compile: no core to link over — " (b/core ctx) " with a manifest naming " (b/artifact ctx)
                                      " (VS_LINK_CORE=0 turns it off)") 3))
                          (b/compile-windowed ctx (:file p) (:single p))))
    (catch :default e
      (if-let [x (:vs.main/exit (ex-data e))]
        (do (b/errln! ctx (ex-message e)) x)
        (throw e)))))
