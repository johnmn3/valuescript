(ns vs.tool.dist
  "dist — THE DISTRIBUTION SHAPES (docs/release/DISTRIBUTION.md, R4): one program, one command, one artifact.
     vs dist static  <app.vs|app.wasm> -o <out>      one statically linked executable (cc -static): the program's
                                                     native objects (vs-aot --objects) and the linked loader
                                                     (vs-load.c -DVS_LOAD_LINKED); libc, pthreads, sqlite inside
     vs dist dynamic <app.vs|app.wasm> -o <out>      the same, dynamically linked, the REPL compiled in (vs compile
                                                     --repl): VS_REPL_ATTACH=1 <out> opens it after the program's
                                                     forms; eval, load-string, load-file at run time
     vs dist jvm     <app.vs|app.wasm> -o <out.jar>  a runnable jar, `java -jar <out.jar>`: the vs_wasm_jar
                                                     (META-INF/vs/caps.edn, the capabilities the module's imports
                                                     prove by vs.toolchain.build-proof, and the module as its `vs`
                                                     leg; kept beside it as <stem>.leg.jar for `clojure
                                                     -M:endive-jit`) with the W7 runner AOT-compiled, Clojure and
                                                     Endive inside (src/hosts/jvm: clojure -M:endive-uber). It runs on
                                                     Endive's JIT with the tier-2 cache at $VS_JIT_CACHE, else
                                                     ~/.cache/vs/jit
   A .vs source compiles first (`vs compile`, beside <out>: <out>.wasm and its .names; for jvm <stem>.wasm); a
   .wasm is used as given (static and dynamic need its .names beside it: a named build). Run by the front
   (`vs dist …`) on the native launcher, the bridge on and `/` preopened: its first word the tree, then the
   words above. Exit 0 built · 1 a step failed (named) · 2 usage."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.host :as h]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.sha256 :as sha]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p]
  (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- dirname [p]
  (let [i (str/last-index-of p "/")] (cond (nil? i) "." (= i 0) "/" :else (subs p 0 i))))

(defn- basename [p]
  (let [i (str/last-index-of p "/")] (if (nil? i) p (subs p (inc i)))))

(defn- strip [s suffix] (if (str/ends-with? s suffix) (subs s 0 (- (count s) (count suffix))) s))

(defn- fail! [msg]
  (binding [*out* *err*] (println (str "dist: " msg)))
  (System/exit 1))

(defn- usage! []
  (binding [*out* *err*]
    (println "usage: vs dist static|dynamic|jvm <app.vs|app.wasm> -o <out>"))
  (System/exit 2))

(defn- run! [what argv opts]
  (let [r (h/proc-run argv (merge {:in :null :out :inherit :err :inherit} opts))]
    (when-not (= 0 (:exit r)) (fail! (str what " failed (exit " (:exit r) "): " (str/join " " (take 8 argv))
                                          (when (> (count argv) 8) " …"))))
    r))

(defn- file-size [p]
  (let [b (wasi/path-read p)] (if (number? b) nil (.-length b))))

(defn- module!
  "the program's module: a .wasm as given, else `vs compile <src> -o <wasm>` (--repl when asked)"
  [root src wasm repl?]
  (if (str/ends-with? src ".wasm")
    src
    (do (run! "compile" (vec (concat [(str root "/bin/vs") "compile" src "-o" wasm] (when repl? ["--repl"])))
              {})
        wasm)))

(defn- link!
  "the linked executable: the module's objects with the linked loader, static or dynamic"
  [root wasm out static?]
  (let [aot (str root "/src/engine/aot")
        objs (vec (remove str/blank? (str/split-lines (:out (run! "vs-aot --objects" [(str aot "/out/vs-aot") "--objects" wasm]
                                                                 {:out :capture})))))
        cc (or (System/getenv "CC") "cc")
        argv (vec (concat [cc "-O2" "-DVS_GUARD" "-DVS_LOAD_LINKED" (str "-I" aot) (str "-I" aot "/out")]
                          (when static? ["-static"])
                          ["-o" out (str aot "/vs-load.c")]
                          objs
                          (when-not static? ["-ldl"])
                          ["-lsqlite3" "-lpthread" "-lm"]))]
    ;; a static glibc warns that the bridge's dlopen (libcurl, for fetch) and getaddrinfo want the build's shared
    ;; glibc at run time: kept on stderr, the link's own
    (run! "link" argv {:err (if static? :null :inherit)})
    (println (str "dist: " (if static? "static" "dynamic") " " out " " (file-size out) " B (" (count objs) " objects)"))))

(defn- pack-jar!
  "the vs_wasm_jar: caps.edn from the module's proven imports, the module its `vs` leg"
  [wasm out stem]
  (let [b (wasi/path-read wasm)
        _ (when (number? b) (fail! (str "cannot read " wasm)))
        p (proof/prove-module! b)
        ns-name (str "dist." stem)
        proven {:vs (:proven p)}
        caps (jar/caps-bytes (jar/caps-manifest (str "//dist:" stem) ns-name proven))
        bytes (jar/zip-store [{:name "META-INF/vs/caps.edn" :bytes caps}
                              {:name (jar/leg-entry-name :vs ns-name) :bytes b}])
        e (wasi/path-write out bytes 0)]
    (when-not (= e 0) (fail! (str "cannot write " out " (errno " e ")")))
    (println (str "dist: jvm " out " " (.-length bytes) " B sha256 " (sha/hex bytes) " (caps " (str/join "," (sort (:proven p))) ")"))))

(defn- run [args]
  (let [[root shape src & more] args
        out (when (and (= 2 (count more)) (= "-o" (first more))) (abs-path (second more)))]
    (when (or (nil? root) (not (contains? #{"static" "dynamic" "jvm"} shape)) (nil? src) (nil? out)) (usage!))
    (let [src (abs-path src)]
      (if (= shape "jvm")
        (let [stem (strip (basename out) ".jar")
              wasm (module! root src (str (dirname out) "/" stem ".wasm") false)
              leg (str (dirname out) "/" stem ".leg.jar")]
          (pack-jar! wasm leg stem)
          (run! "the app jar (clojure -M:endive-uber)" ["clojure" "-M:endive-uber" leg out] {:cwd (str root "/src/hosts/jvm")}))
        (let [wasm (module! root src (str out ".wasm") (= shape "dynamic"))]
          (link! root wasm out (= shape "static"))))
      0)))

(System/exit (run (vec *command-line-args*)))
