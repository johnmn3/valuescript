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

(defn- err1 [& lines] {:exit 1 :err (str (str/join "\n" lines) "\n")})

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
        (= a "-version") {:exit 0 :err (str "Clojure CLI version " cli-version "\n")}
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
      (let [said (atom [])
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
  [{:clojure.error/keys [class cause line source symbol]} spec]
  (let [loc (str (or source "REPL") ":" (or line 1))
        n (last (str/split (if class (name class) "") #"\."))
        at (if symbol (str symbol " ") "")]
    (if spec
      (str "Execution error - invalid arguments to " symbol " at (" loc ").\n" spec)
      (str "Execution error" (if (contains? #{nil "" "Exception" "RuntimeException"} n) (if (= "" n) " ()" "") (str " (" n ")"))
           " at " at "(" loc ").\n" (if (nil? cause) "null" cause) "\n"))))

(defn error-report
  "the text an uncaught error's program left, as clojure.main reports it: [message, the report's map]"
  [text]
  (let [{:keys [trace spec]} (edn/read-string {:default tagged-literal} text)
        triage (error-triage trace)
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

(def pprint-program
  "prints, or writes to a file, the EDN its first argument spells as clojure.pprint lays it out; the second is
   {:margin n :miser n :sorted b :ns-maps b :file path}"
  (str "(ns vs.clj-pprint (:require [clojure.edn :as edn] [clojure.pprint :as pp]))\n"
       "(let [[v {:keys [margin miser sorted ns-maps file]}] (map (fn [s] (edn/read-string {:default tagged-literal} s)) *command-line-args*)\n"
       "      s (binding [*print-namespace-maps* (boolean ns-maps) pp/*print-right-margin* (or margin 72) pp/*print-miser-width* (or miser 40)]\n"
       "          (with-out-str (pp/pprint (if sorted (into (sorted-map) v) v))))]\n"
       "  (if file (spit file s) (do (print s) (flush))))\n"))

(defn main-program
  "the program of `-m n`: clojure.main's, n required and its -main applied to the run's arguments"
  [n]
  (str "(ns vs.clj-main (:require [" n "]))\n(apply " n "/-main *command-line-args*)\n"))
