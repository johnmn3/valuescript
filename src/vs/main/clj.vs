;; clj.vs — the Clojure CLI's grammar and its class path cache (ns vs.main.clj): what the script `clojure` (1.12.1.1550)
;; does before a JVM starts, in ValueScript. The class path itself is vs.main.deps's (clojure.tools.deps).
;;
;; The grammar is the script's option loop, option for option: clj-opts first, then one exec-opt (-M, -X, -T, or none),
;; then that mode's arguments, verbatim. The answers it gives itself (an unsupported option, --help) are the script's text.
;; The class path is kept as the script keeps it: in .cpcache beside a deps.edn that can be written, else in the user's
;; cache folder, refreshed when a deps.edn, a manifest or a missing jar says so. The files are this front's own
;; (vs-<key>.edn): a JVM `clojure` in the same project neither reads nor breaks on them.
(ns vs.main.clj
  "The Clojure CLI's options, its config files, and the class path kept between runs."
  (:require [clojure.edn :as edn]
            [clojure.string :as str]
            [vs.main.deps :as deps]
            [vs.main.deps-api :as api]
            [vs.main.fs :as fs]
            [vs.toolchain.session :as ses]))

(def cli-version "1.12.1.1550")

(defn- err1 [& lines] {:exit 1 :err (str/join "\n" lines)})   ; vs.main/main ends the line

(defn- gone [o] (err1 (str o " is no longer supported, use -A with repl, -M for main, -X for exec, -T for tool")))

(defn parse
  "The script's option loop over `args`: an answer {:exit n …}, or
   {:mode :repl|:main|:exec|:tool :aliases \":a:b\" :repl-aliases \":c\" :tool-name s :sdeps s :scp s :threads s
    :jvm-opts [s …] :args [s …]} and a true for each of :path :tree :trace :force :repro :verbose :describe :prep :pom"
  [args]
  (loop [args (seq args) o {:mode :repl :jvm-opts [] :repl-aliases ""}]
    (let [a (first args) more (next args)
          has (fn [p] (str/starts-with? a p))
          done (fn [m] (assoc (merge o m) :args (vec more)))]
      (cond
        (nil? a) (assoc o :args [])
        (= a "-version") {:exit 0 :err (str "Clojure CLI version " cli-version)}
        (= a "--version") {:exit 0 :out (str "Clojure CLI version " cli-version "\n")}
        (has "-J") (recur more (update o :jvm-opts conj (subs a 2)))
        (has "-R") (gone "-R")
        (has "-C") (gone "-C")
        (has "-O") (gone "-O")
        (= a "-A") (err1 "-A requires an alias")
        (has "-A") (recur more (update o :repl-aliases str (subs a 2)))
        (= a "-M") (done {:mode :main})
        (has "-M") (done {:mode :main :aliases (subs a 2)})
        (= a "-X") (done {:mode :exec})
        (has "-X") (done {:mode :exec :aliases (subs a 2)})
        (has "-T:") (done {:mode :tool :aliases (subs a 2)})
        (= a "-T") (done {:mode :tool})
        (has "-T") (done {:mode :tool :tool-name (subs a 2)})
        (= a "-P") (recur more (assoc o :prep true))
        (= a "-Sdeps") (recur (next more) (assoc o :sdeps (first more)))
        (= a "-Scp") (recur (next more) (assoc o :scp (first more)))
        (= a "-Sthreads") (recur (next more) (assoc o :threads (first more)))
        (= a "-Spath") (recur more (assoc o :path true))
        (= a "-Sverbose") (recur more (assoc o :verbose true))
        (= a "-Strace") (recur more (assoc o :trace true))
        (= a "-Sdescribe") (recur more (assoc o :describe true))
        (= a "-Sforce") (recur more (assoc o :force true))
        (= a "-Srepro") (recur more (assoc o :repro true))
        (= a "-Stree") (recur more (assoc o :tree true))
        (= a "-Spom") (recur more (assoc o :pom true))
        (= a "-Sresolve-tags") (err1 "Option changed, use: clj -X:deps git-resolve-tags")
        ;; cohost's own option, of the hosts whose body is compiled apart
        (= a "-Sbuild-dir") (err1 "-Sbuild-dir is only for cohost's compiled bodies (:cljs, :squint)")
        (has "-S") (err1 (str "Invalid option: " a))
        (or (= a "-h") (= a "--help") (= a "-?")) (if (= "" (:repl-aliases o)) (assoc o :help true :args []) (assoc o :args (vec args)))
        (= a "--") (assoc o :args (vec more))
        :else (assoc o :args (vec args))))))

(defn kws "\":a:b/c\" as [:a :b/c]" [s]
  (mapv keyword (remove (fn [x] (= x "")) (str/split (or s "") #":"))))

(defn aliases "the aliases a resolution takes, in the script's order: -M's / -X's / -T's, then -A's" [o]
  (vec (concat (kws (:aliases o)) (kws (:repl-aliases o)))))

(defn- env [ctx k] (let [v (get (:env ctx) k)] (when (and v (not= v "")) v)))

(defn config
  "the script's folders and files for a run with `o`"
  [ctx o]
  (let [pwd (:pwd ctx)
        dir (or (env ctx "CLJ_CONFIG")
                (when-let [x (env ctx "XDG_CONFIG_HOME")] (str x "/clojure"))
                (str (or (env ctx "HOME") "") "/.clojure"))
        user-cache (or (env ctx "CLJ_CACHE")
                       (when-let [x (env ctx "XDG_CACHE_HOME")] (str x "/clojure"))
                       (str dir "/.cpcache"))
        project? (fs/file? (str pwd "/deps.edn"))
        user (when-not (:repro o) (str dir "/deps.edn"))]
    {:dir dir :user-deps (str dir "/deps.edn") :user user :project "deps.edn" :project? project?
     :cache (if project? ".cpcache" user-cache) :user-cache user-cache
     :paths (vec (remove nil? [user "deps.edn"]))}))

(defn- abs [ctx p] (if (str/starts-with? p "/") p (str (:pwd ctx) "/" p)))

(defn cache-key [ctx cfg o]
  (.slice (ses/sha (str "vs-clj 1\n" deps/clojure-version "\n" (:repl-aliases o) "|" (when (= :main (:mode o)) (:aliases o))
                        "|" (when (= :exec (:mode o)) (:aliases o)) "|" (:sdeps o) "|" (:tool-name o) "|"
                        (when (= :tool (:mode o)) (:aliases o)) "|" (if (= :tool (:mode o)) "tool" "")
                        (if (= "new" (:tool-name o)) (:vsroot ctx) "") "\n"
                        (if (= (:cache cfg) ".cpcache") "" (:pwd ctx)) "\n"
                        (str/join "|" (map (fn [p] (if (fs/file? (abs ctx p)) p "NIL")) (:paths cfg)))))
          0 16))

(defn- kept-name [ctx cfg o] (str (:cache cfg) "/vs-" (cache-key ctx cfg o)))

(defn describe-text
  "the script's -Sdescribe, key for key, its closing brace left for what vs.main adds; the install folder is this tree's"
  [ctx o]
  (let [cfg (config ctx o) q pr-str]
    (str "{:version " (q cli-version)
         "\n :config-files [" (str/join " " (map q (filter (fn [p] (fs/file? (abs ctx p))) (:paths cfg)))) "]"
         "\n :config-user " (q (or (:user cfg) "")) "\n :config-project " (q (:project cfg)) "\n :install-dir " (q (:vsroot ctx))
         "\n :config-dir " (q (:dir cfg)) "\n :cache-dir " (q (:cache cfg))
         "\n :force " (boolean (:force o)) "\n :repro " (boolean (:repro o))
         "\n :main-aliases " (q (if (= :main (:mode o)) (or (:aliases o) "") "")) "\n :repl-aliases " (q (:repl-aliases o)))))

(defn verbose-text
  "the script's -Sverbose, line for line, over this front's files (cp_file is the kept class path)"
  [ctx o]
  (let [cfg (config ctx o)]
    (str (str/join (map (fn [[k v]] (str k (apply str (repeat (- 12 (count k)) " ")) " = " v "\n"))
                        [["version" cli-version] ["install_dir" (:vsroot ctx)] ["config_dir" (:dir cfg)] ["config_paths" (str/join " " (:paths cfg))]
                         ["root_deps" (str (:vsroot ctx) "/src/vs/main/deps.vs")] ["user_deps" (:user cfg)] ["project_deps" (:project cfg)]
                         ["cache_dir" (:cache cfg)] ["cp_file" (str (kept-name ctx cfg o) ".edn")]]))
         "\n")))

(defn stale?
  "the script's test of a kept class path: a deps.edn, a tool's own file, an -Sdeps file or a manifest newer than it, a
   manifest gone, or a jar of it gone"
  [ctx cfg o file kept]
  (let [t (fs/mtime file)
        newer? (fn [p] (let [p (abs ctx p)] (and (fs/file? p) (> (or (fs/mtime p) 0) t))))]
    (or (:force o) (:trace o) (:tree o) (:prep o) (nil? kept) (nil? t)
        (some newer? (:paths cfg))
        (and (:tool-name o) (newer? (str (:dir cfg) "/tools/" (:tool-name o) ".edn")))
        (and (:sdeps o) (not (str/starts-with? (:sdeps o) "{")) (newer? (:sdeps o)))
        (some (fn [e] (and (str/ends-with? e ".jar") (not (fs/file? (abs ctx e))))) (:roots kept))
        (some (fn [m] (or (not (fs/file? (abs ctx m))) (newer? m))) (:manifests kept))
        false)))

(defn- tool-args
  "make-classpath2's tool mode: a tool by name, or -T:alias, takes the project's own deps and paths off"
  [cfg o]
  (when (and (= :tool (:mode o)) (or (:tool-name o) (:aliases o)))
    (merge {:replace-deps {} :replace-paths ["."]}
           (when (and (:tool-name o) (not (:aliases o))) (api/tool-args (:user-deps cfg) (:tool-name o))))))

(defn- sdeps
  "-Sdeps' map, or the file it names; for `-Tnew` (deps-new) with cohost's project template beside it, as cohost's own CLI
   gives it (bin/cohost with-templates): `vs -Tnew create :template cohost/app :name acme/myapp`"
  [ctx o]
  (let [x (when-let [s (:sdeps o)]
            (if (str/starts-with? (str/trim s) "{")
              (deps/read-edn s)
              (let [f (abs ctx s)] (if (fs/file? f) f (throw (ex-info (str "Extra deps file not found: " s) {}))))))]
    (if (= "new" (:tool-name o))
      (update (if (string? x) (deps/read-edn (fs/read-text x)) (or x {}))
              :deps merge {'cohost/templates {:local/root (str (:vsroot ctx) "/vendor/cohost/templates/cohost-app")}})
      x)))

(defn resolve!
  "the class path for a run with `o`, kept or resolved: {:roots [entry …] :argmap m :basis file :trace t :err [line …]}; an
   :error is the resolution's message (the script prints it and exits 1)"
  [ctx o]
  (let [cfg (config ctx o)
        key (cache-key ctx cfg o)
        at (fn [d] (str (abs ctx d) "/vs-" key ".edn"))
        file (at (:cache cfg))
        kept (when-let [s (and (fs/file? file) (fs/read-text file))] (try (deps/read-edn s) (catch :default _ nil)))]
    (if-not (stale? ctx cfg o file kept)
      (assoc kept :kept true :file file)
      (let [said (atom (if (:verbose o) ["Refreshing classpath"] []))
            als (aliases o)]
        (try
          (let [r (deps/with-context
                   {:env (:env ctx) :pwd (:pwd ctx) :err (fn [l] (swap! said conj l)) :now (System/currentTimeMillis) :threads (:threads o)}
                   (fn []
                     (let [extra (sdeps ctx o)
                           args (merge (tool-args cfg o) (when (or (:tree o) (:trace o)) {:trace true}))
                           b (deps/create-basis (cond-> {:user (when (and (:user cfg) (fs/file? (abs ctx (:user cfg)))) (:user cfg))
                                                         :project (when (:project? cfg) "deps.edn") :extra extra :aliases als}
                                                  (seq args) (assoc :args args)))
                           un (deps/undeclared b als)]
                       (when (seq un)
                         (swap! said conj (str "WARNING: Specified aliases are undeclared and are not being used: " (pr-str un))))
                       (when-let [up (seq (deps/unprepped (:libs b)))]
                         (throw (ex-info (str "The following libs must be prepared before use: " (pr-str (vec up))) {})))
                       (when (and (seq (:main-opts (:argmap b))) (seq (kws (:repl-aliases o))))
                         (swap! said conj "WARNING: Use of :main-opts with -A is deprecated. Use -M instead."))
                       {:roots (:classpath-roots b) :argmap (:argmap b) :manifests (deps/manifests (:libs b)) :whole b
                        :libs (:libs b) :trace (:trace (meta (:libs b)))})))]
            (or
             (when-not (or (:tree o) (:trace o))
               ;; the basis beside it, for clojure.java.basis; a project folder that cannot be written keeps both in the user's
               (some (fn [d]
                       (let [f (at d) bf (str (subs f 0 (- (count f) 4)) ".basis") k (assoc (dissoc r :trace :libs :whole) :basis bf)]
                         (when (and (fs/mkdirs (abs ctx d))
                                    (fs/write-file bf (binding [*print-namespace-maps* false] (pr-str (:whole r))))
                                    (fs/write-file f (pr-str k)))
                           (assoc k :err @said :file f))))
                     [(:cache cfg) (:user-cache cfg)]))
             (assoc r :err @said :file file)))
          (catch :default e {:err @said :error (ex-message e)}))))))

(defn java-props
  "a run's Java properties as java.lang.System reads them (VS_JAVA_PROPS, one `k=v` a line): the -D words of the aliases'
   :jvm-opts, then the command line's -J ones, then `clojure.basis`, the basis's file, as the script's java command line has
   them. Any other JVM option configures a JVM and nothing here"
  [o r]
  (str/join "\n" (concat (keep (fn [w] (when (str/starts-with? w "-D") (subs w 2))) (concat (:jvm-opts (:argmap r)) (:jvm-opts o)))
                         (when (:basis r) [(str "clojure.basis=" (:basis r))]))))

(defn implicit-main-warning "the script's line for clojure.main arguments given without -M" [o]
  (str "WARNING: Implicit use of clojure.main with options is deprecated, use -M " (str/join " " (:args o))))

(defn main-args
  "clojure.main's arguments for a run: the aliases' :main-opts (the last alias's, under -M), then the command line's"
  [o r]
  (vec (concat (when (= :main (:mode o)) (map str (:main-opts (:argmap r)))) (:args o))))

;; ── -X and -T: clojure.run.exec ─────────────────────────────────────────

(defn- exec-err [& msg] (throw (ex-info (str/join " " msg) {:exec-msg true})))

(defn- read-one [a]
  (try (edn/read-string {:default tagged-literal} a) (catch :default _ (exec-err "Unreadable arg:" (pr-str a)))))

(defn- read-all "every form of the text `s`" [s]
  (try (edn/read-string {:default tagged-literal} (str "[" s "\n]")) (catch :default _ (exec-err "Unreadable arg:" (pr-str s)))))

(defn read-args "the command line's words as data; `-` takes the rest from standard input" [args stdin]
  (loop [as (seq args) out []]
    (cond (nil? as) out
          (= "-" (first as)) (into out (read-all (stdin)))
          :else (recur (next as) (conj out (read-one (first as)))))))

(defn- parse-fn
  "{:function s :overrides [k v …] :trailing m} of [fn] (kpath v)* map?: exec's spec, whose optional function yields when
   the words pair up only without it"
  [args]
  (when (seq args)
    (let [parse (fn [f kvs] (cond (even? (count kvs)) {:function f :overrides kvs}
                                  (map? (peek kvs)) {:function f :overrides (pop kvs) :trailing (peek kvs)}))]
      (or (when (symbol? (first args)) (parse (first args) (vec (rest args))))
          (parse nil args)
          (exec-err "Problem parsing arguments: " (with-out-str (println "Insufficient input" args)))))))

(defn- qualify [f als dflt]
  (cond (not (symbol? f)) (exec-err "Expected function symbol:" f)
        (namespace f) (if-let [n (get als (symbol (namespace f)))] (symbol (str n) (name f)) f)
        dflt (symbol (str dflt) (str f))
        :else (exec-err "Unqualified function can't be resolved:" f)))

(defn exec-call
  "what -X / -T runs: {:fn ns/name :args {…}}, or {:error line}"
  [o r stdin]
  (try
    (let [{:keys [exec-fn exec-args ns-aliases ns-default]} (:argmap r)
          {:keys [function overrides trailing]} (parse-fn (read-args (:args o) stdin))
          f (or function exec-fn)]
      (when (nil? f)
        (if (symbol? (first overrides))
          (exec-err "Key is missing value:" (last overrides))
          (exec-err "No function found on command line or in :exec-fn")))
      {:fn (qualify f ns-aliases ns-default)
       :nss {:ns-default ns-default :ns-aliases ns-aliases}
       :args (merge (reduce (fn [m [k v]] (if (sequential? k) (assoc-in m k v) (assoc m k v))) exec-args (partition-all 2 overrides))
                    trailing)})
    (catch :default e (if (:exec-msg (ex-data e)) {:error (ex-message e)} (throw e)))))

(defn- own-argmap
  "the alias arguments of a -X / -T run that may name a program of vs.main.deps-api, without a class path; nil for any other run"
  [ctx cfg o]
  (cond
    (and (= :tool (:mode o)) (= "tools" (:tool-name o))) (api/tool-args (:user-deps cfg) "tools")
    (some #{:deps} (aliases o))
    (:argmap (deps/create-basis {:user (:user cfg) :project (when (:project? cfg) "deps.edn")
                                 :extra (sdeps ctx o)
                                 :aliases (aliases o) :args (merge (tool-args cfg o) {:skip-cp true})}))))

(defn own-run
  "a -X / -T run of the CLI's own programs (vs.main.deps-api) -> its exit code, or nil when the run is any other. `io` as
   deps-api's *io*, with :err and :stdin"
  [ctx o io]
  (when (or (:pom o) (contains? #{:exec :tool} (:mode o)))
    (let [cfg (config ctx o)
          user (when (and (:user cfg) (fs/file? (abs ctx (:user cfg)))) (:user cfg))
          dctx {:env (:env ctx) :pwd (:pwd ctx) :err (:err io) :now (System/currentTimeMillis) :threads (:threads o)}]
      (api/ensure-tools! (:user-deps cfg))
      (if (:pom o)
        ;; -Spom: clojure.tools.deps.script.generate-manifest2, which is mvn-pom over the run's aliases and -Sdeps
        (let [f 'clojure.tools.deps.cli.api/mvn-pom args {:aliases (aliases o) :extra (sdeps ctx o)}]
          (api/run-program dctx (assoc io :user user :user-deps (:user-deps cfg)) f (api/program f args) args))
        (when-let [m (deps/with-context dctx (fn [] (own-argmap ctx cfg o)))]
          (let [c (exec-call o {:argmap m} (:stdin io))]
            (if (:error c)
              (do ((:err io) (:error c)) 1)
              (when-let [p (api/program (:fn c) (:args c))]
                (api/run-program dctx (assoc io :user user :user-deps (:user-deps cfg)) (:fn c) p (:args c))))))))))

(defn prep-call
  "how a prep function runs (clojure.tools.deps/exec-prep!): in its library's folder `ctx`'s :pwd, under its alias, the
   folder and the alias's deps alone on the path -> {:roots [entry …] :fn ns/name}"
  [ctx alias f]
  (deps/with-context {:env (:env ctx) :pwd (:pwd ctx) :err (:err ctx) :now (System/currentTimeMillis)}
    (fn []
      (let [b (deps/create-basis {:project :standard :aliases [alias] :args {:replace-deps {} :replace-paths ["."]}})
            {:keys [ns-aliases ns-default]} (:argmap b)]
        {:roots (:classpath-roots b) :fn (qualify f ns-aliases ns-default)}))))

;; ── an uncaught error's report: clojure.main's, of what vs.cohost.report wrote ─────────

;; ── a compile's failure, as clojure.lang.Compiler throws it ─────────

(defn- scan
  "[places open]: for each place the text `t` holds the symbol `s`, in order, where the innermost list around it opens, -1
   when it stands in no list; and the brackets `t` leaves open, a list's as its index i, another's as -1-i. Strings, comments and characters are crossed; a vector, a map or a set is no list: Clojure's reader
   marks a line on lists alone"
  [t s]
  (let [len (count t)
        at (fn [i] (when (< i len) (subs t i (inc i))))
        past (fn [i c] (let [j (str/index-of t c i)] (if j (inc j) len)))
        ends? (fn [c] (or (nil? c) (contains? #{" " "\n" "\t" "\r" "," "(" ")" "[" "]" "{" "}" "\"" ";" "'" "`" "~" "@" "^" "#"} c)))]
    (loop [i 0 open [] out []]
      (let [c (at i)]
        (cond
          (nil? c) [out open]
          (= c ";") (recur (past i "\n") open out)
          (= c "\"") (recur (loop [j (inc i)] (let [d (at j)] (cond (or (nil? d) (= d "\"")) (inc j) (= d "\\") (recur (+ j 2)) :else (recur (inc j))))) open out)
          (= c "\\") (recur (loop [j (+ i 2)] (if (ends? (at j)) j (recur (inc j)))) open out)
          (= c "(") (recur (inc i) (conj open i) out)
          (contains? #{"[" "{"} c) (recur (inc i) (conj open (- -1 i)) out)
          (contains? #{")" "]" "}"} c) (recur (inc i) (if (seq open) (pop open) open) out)
          (ends? c) (recur (inc i) open out)
          :else (let [j (loop [j (inc i)] (if (and (ends? (at j)) (not (contains? #{"'" "#"} (at j)))) j (recur (inc j))))]
                  (recur j open (if (= s (subs t i j)) (conj out (or (last (remove neg? open)) -1)) out))))))))

(defn- lists-of [t s] (first (scan t s)))

(defn- line-of [t i] (inc (count (filter (fn [c] (= (str c) "\n")) (subs t 0 i)))))

(defn- read-place
  "[source line column] of the place `rest` (vs.main.build/read-rest's) in the program's own `sources`, as Clojure's reader
   counts it: past the character that stopped it, and for the end of the text the line after its last. nil when it is in
   none: an -e's (its forms are printed anew for the program), or a source that does not read the same there"
  [rest cause sources]
  (when-let [[_ n line] (when rest (re-find #"^([0-9]+) (.*)$" rest))]
    (loop [n (parse-long n) ss (reverse (filter :own sources))]
      (when-let [{:keys [text eval] :as s} (first ss)]
        (let [len (count text) i (- len n) line (edn/read-string line)]
          (cond
            eval nil
            (neg? i) (recur (- n len 1) (next ss))   ;; an -i file's text and a line break come before what follows it
            (or (= n 0) (str/starts-with? cause "EOF while reading"))
            [s (+ (line-of text len) (if (or (= text "") (str/ends-with? text "\n")) 0 1)) 1]
            (str/starts-with? (subs text i) line)
            [s (line-of text i) (+ (- i (inc (or (str/last-index-of (subs text 0 i) "\n") -1))) 1
                                   (if (str/starts-with? cause "Unmatched delimiter") 1 0))]))))))

(defn- read-error
  "a compile stopped by the reader, as clojure.main's error text (compile-error): `cause` is what the reader said"
  [cause rest sources]
  (let [[{:keys [name text] :as s} line column] (read-place rest cause sources)
        ;; Clojure names the line of the innermost bracket left open, VS's reader the bracket it wants
        cause (if (str/starts-with? cause "EOF while reading, expected ")
                (str "EOF while reading"
                     (when-let [i (when s (last (second (scan text ""))))] (str ", starting at line " (line-of text (if (neg? i) (- -1 i) i)))))
                cause)
        source (or name "NO_SOURCE_PATH")
        data (if s
               (array-map :clojure.error/phase :read-source :clojure.error/line line :clojure.error/column column :clojure.error/source source)
               {:clojure.error/phase :read-source})]
    (pr-str {:trace {:via [{:type 'clojure.lang.Compiler$CompilerException
                            :message (str "Syntax error reading source at (" (if s (str source ":" line ":" column) "REPL:1") ").")
                            :data data}
                           {:type 'java.lang.RuntimeException :message cause}]
                     :trace [] :cause cause :phase :read-source}
             :spec nil})))

(defn compile-error
  "a failed compile's `log`, as the text of the error clojure.main reports for it (error-report reads it): the message of
   the session's first E row or the windowed compile's X row (boot.vs: `X <stage> 0 <pages> <message>`, 2 the analysis, 3
   the IR), in a CompilerException of its place in one of `sources` ({:name :text}, in order). It is
   found by the failed form's own text (the log's `session: form` line); an X row may name no form, and then the place is
   the unresolved symbol's when the sources hold it once. When only one source can be the one that failed and the place in
   it is not known, the place is its 0:0, as Clojure's own is for a form with no line. An error of stage 1 is the
   reader's (read-error). nil when the log has neither row: the
   compile did not fail on the program"
  [log sources]
  (let [after (fn [p] (some (fn [l] (when (str/starts-with? l p) (subs l (count p)))) (str/split-lines log)))
        [_ msg] (if-let [r (after "vs: compile: session: E row fails the compile: E ")]
                  (re-find #"^[0-9]+ [0-9]+ [^ ]+ [^ ]+ [^ ]+ [^ ]+ (.*)$" r)
                  (when-let [r (or (after "X 1 ") (after "X 2 ") (after "X 3 "))] (re-find #"^[0-9]+ [0-9]+ (.*)$" r)))
        [_ cause] (when msg (re-find #"^(.*) \(line [0-9]+, col [0-9]+\)$" msg))]
    (cond
      (nil? msg) nil
      cause (read-error cause (after "vs: compile: session: rest ") sources)
      :else
      (let [form (when-let [f (after "vs: compile: session: form ")] (edn/read-string f))
            ;; -e's form, out of what prints its value (vs.main.read/printed-forms)
            form (if-let [j (when (and form (str/starts-with? form "(let [vs--v ")) (str/index-of form "\n] (when (some? vs--v)"))]
                   (subs form 12 j) form)
            sym (second (re-find #"^Unable to resolve symbol: ([^ ]+) in this context$" msg))
            place-at (fn [{:keys [name text]} i]
                       (let [before (subs text 0 (max i 0)) nl (str/last-index-of before "\n")]
                         (into {:clojure.error/source (or name "NO_SOURCE_PATH")}
                               (if (neg? i)
                                 {:clojure.error/line 0 :clojure.error/column 0}
                                 {:clojure.error/line (inc (count (filter (fn [c] (= (str c) "\n")) before)))
                                  :clojure.error/column (if nl (- (count before) nl) (inc (count before)))}))))
            place (cond
                    (and form (not= form ""))
                    (some (fn [{:keys [text] :as s}]
                            (when-let [o (when text (str/index-of text form))]
                              (let [i (if sym (or (first (lists-of form sym)) -1) (if (str/starts-with? form "(") 0 -1))]   ;; a macro's own symbol: -1
                                (place-at s (if (neg? i) i (+ o i))))))
                          sources)
                    (nil? form)
                    (let [found (if sym
                                  (mapcat (fn [s] (map (fn [i] [s i]) (when (:text s) (lists-of (:text s) sym)))) sources)
                                  (map (fn [s] [s -1]) sources))]
                      (cond (= 1 (count found)) (apply place-at (first found))
                            (= 1 (count (distinct (map first found)))) (place-at (ffirst found) -1))))
            {:clojure.error/keys [source line column]} place
            at (if place (str (when-not (= source "NO_SOURCE_PATH") (str source ":")) line ":" column) "REPL:1")]
        (pr-str {:trace {:via [{:type 'clojure.lang.Compiler$CompilerException
                                :message (str "Syntax error compiling at (" at ").")
                                :data (if place
                                        (array-map :clojure.error/phase :compile-syntax-check :clojure.error/line line
                                                   :clojure.error/column column :clojure.error/source source)
                                        {:clojure.error/phase :compile-syntax-check})}
                               {:type 'java.lang.RuntimeException :message msg}]
                         :trace [] :cause msg :phase :compile-syntax-check}
                 :spec nil})))))

(defn- compile-triage
  "clojure.main/ex-triage of a compile's error"
  [{:keys [via]}]
  (let [{:clojure.error/keys [phase line column source]} (:data (first via))
        {:keys [type message]} (last via)
        file? (not (contains? #{nil "NO_SOURCE_FILE" "NO_SOURCE_PATH"} source))
        type (when-not (= phase :read-source) type)]
    (into (array-map :clojure.error/phase phase)
          (concat (when line [[:clojure.error/line line] [:clojure.error/column column]])
                  (when file? [[:clojure.error/source (last (str/split source #"/"))] [:clojure.error/path source]])
                  (when type [[:clojure.error/class type]])
                  [[:clojure.error/cause message]]))))

(defn error-triage
  "clojure.main/ex-triage of an uncaught error's data. This runtime keeps no stack (java.lang.Throwable), so :trace is
   empty and the report names no function and no line, as clojure.main's own does for a throwable without one"
  [{:keys [via trace]}]
  (let [{:keys [type message data]} (last via)
        [_ _ file line] (first trace)
        caller (:clojure.spec.test.alpha/caller data)
        f (:clojure.spec.alpha/fn data)
        file (first (remove (fn [x] (contains? #{nil "NO_SOURCE_FILE" "NO_SOURCE_PATH"} x)) [(:file caller) file]))
        line (or (:line caller) line)]
    (assoc (cond-> {:clojure.error/class type}
             line (assoc :clojure.error/line line)
             message (assoc :clojure.error/cause message)
             f (assoc :clojure.error/symbol f)
             file (assoc :clojure.error/source file)
             (:clojure.spec.alpha/problems data) (assoc :clojure.error/spec data))
           :clojure.error/phase :execution)))

(defn error-message
  "clojure.main/ex-str of a triage; `spec` is a spec error's explanation, printed by the program"
  [{:clojure.error/keys [class cause line column source path symbol phase]} spec]
  (let [loc (str (or path source "REPL") ":" (or line 1) (when column (str ":" column)))
        n (last (str/split (if class (name class) "") #"\."))
        at (if symbol (str symbol " ") "")]
    (cond
      (= phase :read-source)
      (str "Syntax error reading source at (" loc ").\n" cause "\n")
      (= phase :compile-syntax-check)
      (str "Syntax error" (if (contains? #{"" "Exception" "RuntimeException"} n) "" (str " (" n ")")) " compiling " at "at (" loc ").\n" cause "\n")
      spec
      (str "Execution error - invalid arguments to " symbol " at (" loc ").\n" spec)
      :else
      (str "Execution error" (if (contains? #{nil "" "Exception" "RuntimeException"} n) (if (= "" n) " ()" "") (str " (" n ")"))
           " at " at "(" loc ").\n" (if (nil? cause) "null" cause) "\n"))))

(def report-opens "vs.cohost.report's frame of the text it leaves on the program's stderr" "\u001evs-report\u001e")
(def report-closes "\u001evs-report-end\u001e\n")

(defn- frame-so-far?
  "is `s` the reporter's frame, or the start of one, with nothing after it: its opening, EDN that names :trace first and
   holds no U+001E (the reporter escapes it), its closing"
  [s]
  (let [head (str report-opens "{:trace ")]
    (if (< (count s) (count head))
      (str/starts-with? head s)
      (and (str/starts-with? s head)
           (let [j (str/index-of s "\u001e" (count head))]
             (or (nil? j) (str/starts-with? report-closes (subs s j))))))))

(defn report-split
  "a reported run's stderr, `t` the text held so far and what came next: [what to print now, what to hold]. Held is only an
   end of `t` that is a frame or may become one: the reporter's is the last thing its program prints, so a frame with text
   after it is the program's own and is printed as it is"
  [t]
  (loop [i (str/index-of t "\u001e")]
    (cond (nil? i) [t ""]
          (frame-so-far? (subs t i)) [(subs t 0 i) (subs t i)]
          :else (recur (str/index-of t "\u001e" (inc i))))))

(defn report-take
  "what a run's stderr held at its end: [the frame's text or nil, what is not of it]"
  [held]
  (if (and (str/starts-with? held report-opens) (str/ends-with? held report-closes))
    [(subs held (count report-opens) (- (count held) (count report-closes))) ""]
    [nil held]))

(defn error-report
  "the text an uncaught error's program left, as clojure.main reports it: [message, the report's map]"
  [text]
  (let [{:keys [trace spec]} (edn/read-string {:default tagged-literal} text)
        _ (when-not (seq (:via trace)) (throw (ex-info "it names no error" {})))
        triage (if (contains? #{:compile-syntax-check :read-source} (:phase trace)) (compile-triage trace) (error-triage trace))
        message (error-message triage spec)]
    [message (array-map :clojure.main/message message :clojure.main/triage triage :clojure.main/trace trace)]))

(defn report-target
  "where a run's error report goes, \"file\" \"stderr\" or \"none\": --report, else the property clojure.main.report, else
   COHOST_MAIN_REPORT (cohost's own word for it), else a file"
  [flag props env]
  (or flag
      (some (fn [l] (when (str/starts-with? l "clojure.main.report=") (subs l 20))) (reverse (str/split-lines (or props ""))))
      (let [e (get env "COHOST_MAIN_REPORT")] (when-not (= e "") e))
      "file"))

(defn exec-program
  "the program that calls `f` (ns/name) with the map its first argument spells; its second is {:ns-default s :ns-aliases m},
   which clojure.run.exec's own vars answer (clojure.tools.deps.cli.help reads them). The arguments are the run's, never
   the program's text: a second call with others runs what the first compiled"
  [f]
  (str "(ns clojure.run.exec (:require [clojure.edn :as edn] [clojure.string :as str]))\n"
       "(def ^:dynamic *ns-default* nil)\n(def ^:dynamic *ns-aliases* nil)\n"
       "(require '[" (namespace f) "])\n"
       "(defn- without-exec [m] (reduce-kv (fn [m k v] (if (and (keyword? k) (= \"clojure.exec\" (namespace k))) m (assoc m k v))) {} m))\n"
       "(defn- invoke [f args]\n"
       "  (let [out (java.io.StringWriter.) err (java.io.StringWriter.) t0 (System/currentTimeMillis)\n"
       "        ret (binding [*out* out *err* err]\n"
       "              (try {:tag :ret :val (f (without-exec args))} (catch Throwable t {:tag :err :val (Throwable->map t)})))\n"
       "        said (fn [m k w] (if (and (= :capture (get args (keyword \"clojure.exec\" (name k)))) (not (str/blank? (str w)))) (assoc m k (str w)) m))]\n"
       "    (binding [*print-namespace-maps* false]\n"
       "      (prn (-> {:tag (:tag ret) :val (pr-str (:val ret)) :ms (- (System/currentTimeMillis) t0)} (said :out out) (said :err err))))))\n"
       "(let [[args nss] (map (fn [s] (edn/read-string {:default tagged-literal} s)) *command-line-args*)]\n"
       "  (binding [*ns-default* (:ns-default nss) *ns-aliases* (:ns-aliases nss)]\n"
       "    (if-let [f (resolve '" f ")]\n"
       "      (if (= :fn (:clojure.exec/invoke args)) (invoke f args) (f args))\n"
       "      (do (binding [*out* *err*] (println \"Namespace " (namespace f) " loaded but function not found: " (name f) "\"))\n"
       "          (System/exit 1)))))\n"))

;; ── clojure.pprint's layout of EDN ───────────────────────────────

(defn- pretty-doc
  "`v` as what the layout reads: a text, or a block {:open :close :sep :kids}"
  [v ns-maps]
  (let [doc (fn [x] (pretty-doc x ns-maps))
        block (fn [open close xs] {:open open :close close :sep " " :kids (mapv doc xs)})]
    (cond
      (map? v) (let [nss (when ns-maps (distinct (map (fn [k] (when (or (keyword? k) (symbol? k)) (namespace k))) (keys v))))
                     n (when (= 1 (count nss)) (first nss))
                     bare (fn [k] (cond (nil? n) k (keyword? k) (keyword (name k)) :else (symbol (name k))))]
                 {:open (if n (str "#:" n "{") "{") :close "}" :sep ", "
                  :kids (mapv (fn [e] (block "" "" [(bare (key e)) (val e)])) v)})
      (vector? v) (block "[" "]" v)
      (set? v) (block "#{" "}" v)
      (sequential? v) (block "(" ")" v)
      :else (pr-str v))))

(defn- flat [d]
  (if (string? d) d (str (:open d) (str/join (:sep d) (map flat (:kids d))) (:close d))))

(defn- laid
  "`d` from column `col`, with `tail` characters after it before the line can break: on one line when that ends inside
   `margin`, else a line for each of its elements"
  [d col tail margin]
  (let [f (flat d)]
    (if (or (string? d) (empty? (:kids d)) (<= (+ col (count f) tail) margin))
      f
      (let [at (+ col (count (:open d))) line (str (str/trimr (:sep d)) "\n" (apply str (repeat at " "))) n (count (:kids d))]
        (str (:open d)
             (str/join line (map-indexed (fn [i k] (laid k at (if (= i (dec n)) (+ tail (count (:close d))) (count (:sep d))) margin))
                                         (:kids d)))
             (:close d))))))

(defn pretty
  "`v` as clojure.pprint lays it out, a line break at its end; `opts` {:margin n :ns-maps b :sorted b}. The front prints
   with it, so no program is compiled to print a report or a listing"
  [v {:keys [margin ns-maps sorted]}]
  (str (laid (pretty-doc (if sorted (into (sorted-map) v) v) ns-maps) 0 0 (or margin 72)) "\n"))

(defn main-program
  "the program of `-m n`: clojure.main's, n required and its -main applied to the run's arguments"
  [n]
  (str "(ns clojure.main.call (:require [" n "]))\n"
       "(let [f (resolve '" n "/-main)]\n"
       "  (when-not f (throw (NullPointerException. " (pr-str "Cannot invoke \"clojure.lang.IFn.applyTo(clojure.lang.ISeq)\" because \"f\" is null") ")))\n"
       "  (apply f *command-line-args*))\n"))

(defn thrown-text
  "what vs.cohost.report writes of an uncaught throwable of `class` (a symbol) saying `message`: for the errors clojure.main
   raises before a program runs"
  [class message]
  (pr-str {:trace {:via [{:type class :message message}] :trace [] :cause message} :spec nil}))
