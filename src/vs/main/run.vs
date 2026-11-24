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

(defn run-program
  "run_program: the CLI's `run` (and with `mode` :eval its `eval` / `-e`): a scratch copy of `file` (eval: of its
   eval_source) compiled and linked (compile_here, the receipts kept, shown only on a failure), then run on the native
   engine with the working directory preopened at / and `args` as its arguments; stdin and stderr the front's, stdout
   the front's or (`capture`) captured. {:exit n :out s}."
  [ctx file mode args capture]
  (let [ctx (b/table-ctx ctx)
        _ (b/check-env* ctx)
        base (let [bn (fs/basename file)] (if (str/ends-with? bn ".vs") bn (str bn ".vs")))
        stem (.slice base 0 (- (.-length base) 3))
        tmp (or (fs/temp-dir (b/tmpdir ctx) "vs-run") (die "run: no scratch directory" 1))
        src (str tmp "/" base)
        text (or (fs/read-text (b/path ctx file)) "")]
    (try
      (when-not (fs/write-file src (if (= mode :eval) (eval-source text (or (fs/read-text (str (:vsroot ctx) "/scripts/eval-render.vs")) "")) text))
        (die (if (= mode :eval) (str "eval: cannot write the program into " tmp) (str "run: cannot copy " file " into " tmp)) 1))
      (let [ctx (-> ctx
                    (assoc-in [:env "VS_SOURCE_DIR"] (or (env ctx "VS_SOURCE_DIR") (fs/cd-pwd (:pwd ctx) (fs/dirname file))))
                    (assoc-in [:env "VS_RUN_COPY"] src))
            cout (atom "") cerr (atom "")
            rc (try (b/compile-here (assoc ctx :sink-out cout :sink-err cerr) src)
                    (catch :default e
                      (if-let [x (:vs.main/exit (ex-data e))] (do (swap! cerr str (ex-message e) "\n") x) (throw e))))]
        (cond
          (or (not= rc 0) (not (fs/file? (str tmp "/" stem ".wasm"))))
          (do (b/err! ctx @cerr)
              (when (= rc 0)
                (die (str "run: the compile completed (rc 0) but wrote no " stem ".wasm — the compile contract (scripts/vs-wasm-leg --help) is unmet by this artifact") 65))
              {:exit rc :out ""})
          :else
          (let [n (count (filter (fn [l] (str/starts-with? l "unresolved callee ")) (rd/source-lines @cerr)))]
            (when (pos? n)
              (b/errln! ctx (str "unresolved callees: " n " (VS_UNRESOLVED=strict to refuse; `vs compile <file>` lists them)")))
            (let [module (str tmp "/" stem ".wasm")
                  ;; THE RUN ENGINE: the interpreter tier with promotion (b/run-engine's measurements, 2026-11-24 4:18–4:25 AM ET)
                  argv (b/program-argv ctx (concat (b/repl-source-args ctx file) ["--dir" (str (:pwd ctx) "::/")]) module args "interp")
                  _ (when (= (first argv) (b/aot ctx)) (b/native-build! ctx module))
                  r (h/proc-run argv {:in :inherit :out (if capture :capture :inherit) :err :inherit})]
              {:exit (:exit r) :out (or (:out r) "")}))))
      (finally (fs/rm-rf tmp)))))

(defn run-eval-file-bb
  "run_eval_file_bb: `-e`'s run of an already-written file — run_program's eval with its output read as the bash's
   $(…) reads it (trailing newlines dropped) and a final `nil` line dropped (bb-style); the run's exit code."
  [ctx file args]
  (let [r (run-program ctx file :eval args true)
        out (loop [o (:out r)] (if (str/ends-with? o "\n") (recur (.slice o 0 (dec (.-length o)))) o))]
    (if (= 0 (:exit r))
      (cond (or (= out "nil") (= out "")) nil
            (str/ends-with? out "\nnil") (b/out! ctx (str (.slice out 0 (- (.-length out) 4)) "\n"))
            :else (b/out! ctx (str out "\n")))
      (when (not= out "") (b/out! ctx (str out "\n"))))
    (:exit r)))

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

(defn default-mesh-note
  "run_default_mesh's choice, which the native front cannot take: the run's workers (--workers, else VS_WORKERS, else
   the online CPUs — `getconf _NPROCESSORS_ONLN`, a host program) — more than one, no THE INLINER's run row
   (VS_INLINING, any word but 0) and no named wasmtime (WASMTIME_BIN) — is the bash's mesh run (vs-embed mesh, the
   threads module). The front has no mesh host (§5a group 6): the program runs on one thread, said on stderr once, as
   the bash says a program the mesh cannot take. nil when the bash runs one thread too."
  [ctx workers]
  (let [w (or workers
              (let [r (h/proc-run ["getconf" "_NPROCESSORS_ONLN"] {:out :capture :err :null :in :null})]
                (or (when (= 0 (:exit r)) (str/trim (or (:out r) ""))) "1")))
        inl (env ctx "VS_INLINING")]
    (when (and (re-matches #"[0-9]+" w) (> (parse-long w) 1) (or (nil? inl) (= inl "0")) (nil? (env ctx "WASMTIME_BIN")))
      "vs: no mesh host in the native front (§5a group 6): running on one thread")))

(defn execute
  "The work of a verb vs.main parsed (its plan's :do): compile, run, eval, -e, count, the clj grammar's runs,
   detranspile, dwarf, src; the exit code. A die anywhere below ends it with its message on stderr."
  [ctx p]
  (try
    (case (:do p)
      :print-sources (do (b/out! ctx (b/print-sources ctx (:file p))) 0)
      :compile (:exit (b/compile-file ctx (:file p) (assoc (:options p) :out (:out (:options p)))))
      :run (do (when-let [n (default-mesh-note ctx (:workers p))] (b/errln! ctx n))
               (:exit (run-program ctx (:file p) :run (:args p) false)))
      :eval (:exit (run-program ctx (:file p) :eval (:args p) false))
      :eval-form (with-scratch ctx "vs-e"
                   (fn [t] (fs/write-file (str t "/e.vs") (str (:form p) "\n"))
                     (run-eval-file-bb ctx (str t "/e.vs") (:args p))))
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
