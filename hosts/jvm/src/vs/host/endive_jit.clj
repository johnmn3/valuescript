(ns vs.host.endive-jit
  "The JVM runner (Bazel build-out IMPL-PLAN §3.7 'Runners', §5 W7-B): runs one leg of a vs_wasm_jar on endive
   (run.endive, the Chicory successor; runtime, wasm and wasi 1.2.0 from Maven Central, run.endive/compiler our build of
   1.2.0 in endive-patch/, its version in the key: see runtime) through endive's JIT
   (run.endive.compiler.MachineFactoryCompiler), with the JIT's output cached in the build-cas tier-2 layout.

     clojure -M:endive-jit <jar> --cache <dir> [--leg <sister>] [--policy cap,cap,…] [--platform <p>] [--input <s>]
                                 [--receipt <out.edn>] [--run-export <name>]

   THE JIT CACHE. endive's compiler takes a run.endive.compiler.Cache (get / putIfAbsent of the compiled machine's
   class bytes). This runner's Cache stores those bytes under the §3.7 key — (module digest, runtime+version,
   target platform, grant shape) — written as the §3.3 action key of vs.toolchain.build-jit/jit-action, so the
   key, the manifest and the markers are byte-for-byte what vs.toolchain.build-cas reads (cas/<digest> + .ok,
   ac/<key> + .ok, log/actions.log, VERSION). endive's own key (sha-256 of the module) is reported beside it.
   A run whose key is present is a HIT: endive loads the cached machine and compiles nothing. What is stored is
   normalize-artifact of endive's bytes (see there), so build-twice digests are equal (IMPL-PLAN §7).

   THE GRANT. The leg's world is its META-INF/vs/caps.edn :caps set (1brc's manifest, consumed as packed);
   the grant is world ∩ --policy. Every import's Layer-2 capability must be in the grant (wasi_snapshot_preview1
   names are mapped with the same preview1-caps table as vs.toolchain.build-proof; component modules strip
   @version), else instantiation is refused naming the capability (exit 3) — no host function is bound for an
   ungranted import. --run-export <name> calls that export after admission under endive's WasiPreview1
   (stdout captured); a refused leg never starts.

   OUTPUT. A deterministic transcript (module digest, endive key, each import bound, the exports and what each
   nullary export returned) on stdout, and an EDN receipt (--receipt): {:label :leg :key :endive-key
   :module-digest :grant :cache :artifact-digest :artifact-size :output :output-digest :machine}.
   Exit 0 · 2 usage · 3 refused (outside grant) · 1 any other failure."
  (:require [clojure.edn :as edn]
            [clojure.string :as str]
            [clojure.java.io :as io]
            [vs.host.endive-fncache :as fnc])
  (:import [java.io ByteArrayOutputStream File]
           [java.nio.charset StandardCharsets]
           [java.nio.file Files Path StandardCopyOption]
           [java.security MessageDigest]
           [java.util.zip ZipFile]
           [run.endive.compiler Cache FunctionCache MachineFactoryCompiler]
           [run.endive.runtime ByteArrayMemory HostFunction ImportFunction ImportValues Instance WasmFunctionHandle]
           [run.endive.wasm.types MemoryLimits]
           [run.endive.wasi WasiExitException WasiOptions WasiPreview1]
           [run.endive.wasm Parser]))

(set! *warn-on-reflection* true)

(defn compiler-version
  "the version of the run.endive/compiler this JVM loaded: our build's manifest Implementation-Version (stamped
   from endive-patch/VERSION by vs.host.endive-patch), else Maven's pom.properties version (a stock jar), else the
   resource vs.host.endive-uber embeds at META-INF/vs/endive-compiler-version when the compiler's classes live in an
   app jar that dropped the compiler manifest. Always the same string the key already names — never a different
   fallback such as stock 1.2.0."
  ^String []
  (let [src (.getCodeSource (.getProtectionDomain MachineFactoryCompiler))
        f (some-> src .getLocation .toURI File.)
        from-jar (when (and f (.isFile f))
                   (with-open [z (ZipFile. f)]
                     (let [entry (fn [nm] (when-let [e (.getEntry z nm)] (with-open [in (.getInputStream z e)] (String. (.readAllBytes in) StandardCharsets/UTF_8))))
                           attr (fn [text k] (some (fn [l] (when (str/starts-with? l (str k ": ")) (str/trim (subs l (+ 2 (count k))))))
                                                   (some-> text str/split-lines)))]
                       (or (attr (entry "META-INF/MANIFEST.MF") "Implementation-Version")
                           (some (fn [l] (when (str/starts-with? l "version=") (str/trim (subs l 8))))
                                 (some-> (entry "META-INF/maven/run.endive/compiler/pom.properties") str/split-lines))))))
        from-res (when-let [url (io/resource "META-INF/vs/endive-compiler-version")]
                   (let [s (str/trim (slurp url))] (when (seq s) s)))]
    (or from-jar
        from-res
        (throw (ex-info (str (if (and f (.isFile f)) f "run.endive/compiler")
                            " names no version (no Implementation-Version, no pom.properties, no META-INF/vs/endive-compiler-version)")
                        {:jar (some-> f str) :location (some-> src .getLocation str)})))))

(def runtime
  "the runtime the §3.7 key names: endive at the loaded compiler's version (our build: 1.2.0-vs-fncache.N; its
   function cache and parallel emission change the class layout, so its bytes must not share stock 1.2.0's key)"
  {:id "endive" :version (compiler-version)})

;; ── canonical EDN + sha256: vs.toolchain.build-keys/canonical-edn, ported for the subset the keys use ──────────

(defn- escape-string [^String s]
  (apply str (map (fn [c]
                    (let [n (int c)]
                      (cond (= c \") "\\\"" (= c \\) "\\\\" (= c \newline) "\\n" (= c \return) "\\r"
                            (= c \tab) "\\t" (< n 32) (format "\\u%04x" n) :else (str c))))
                  s)))

(defn canonical-edn [x]
  (cond (nil? x) "nil"
        (true? x) "true"
        (false? x) "false"
        (string? x) (str "\"" (escape-string x) "\"")
        (keyword? x) (str ":" (when-let [n (namespace x)] (str n "/")) (name x))
        (symbol? x) (str (when-let [n (namespace x)] (str n "/")) (name x))
        (integer? x) (str (long x))
        (map? x) (str "{" (str/join " " (map (fn [e] (str (canonical-edn (key e)) " " (canonical-edn (val e))))
                                             (sort-by (fn [e] (canonical-edn (key e))) x))) "}")
        (set? x) (str "#{" (str/join " " (sort (map canonical-edn x))) "}")
        (sequential? x) (str "[" (str/join " " (map canonical-edn x)) "]")
        :else (throw (ex-info (str "no canonical encoding for " (pr-str x)) {}))))

(defn- hex [^bytes b] (apply str (map (fn [x] (format "%02x" (bit-and (int x) 255))) b)))
(defn sha256-bytes [^bytes b] (hex (.digest (MessageDigest/getInstance "SHA-256") b)))
(defn- utf8 ^bytes [^String s] (.getBytes s StandardCharsets/UTF_8))
(defn sha256-str [s] (sha256-bytes (utf8 s)))

;; ── the §3.7 key, as vs.toolchain.build-jit/jit-action keys it ───────────────────────────────────────────────

(defn runtime-digest [rt] (sha256-str (canonical-edn {:id (str (:id rt)) :version (str (:version rt))})))

(defn jit-action [md rt platform grant]
  {:rule (keyword "vs-jit" "1")
   :tool {:id (str (:id rt)) :digest (runtime-digest rt)}
   :cmd ["jit" "--platform" (str platform)]
   :env {}
   :inputs [md]
   :sister :jvm
   :unit :ns
   :grant grant})

(defn action-key [a] (sha256-str (canonical-edn a)))

(defn grant-shape [world policy]
  (vec (sort (if (nil? policy) (set world) (filter (set policy) world)))))

;; ── the tier-2 store (vs.toolchain.build-cas layout) ─────────────────────────────────────────────────────────

(def version-line "vs-build-cas 1")

(defn- path ^Path [& parts] (Path/of ^String (str/join "/" parts) (into-array String [])))
(defn- read-bytes [^Path p] (when (Files/exists p (into-array java.nio.file.LinkOption [])) (Files/readAllBytes p)))
(defn- publish! [root ^Path p ^bytes b]
  (Files/createDirectories (.getParent p) (into-array java.nio.file.attribute.FileAttribute []))
  (let [t (path root "tmp" (str (.getFileName p) "." (System/nanoTime) ".tmp"))]
    (Files/createDirectories (.getParent t) (into-array java.nio.file.attribute.FileAttribute []))
    (Files/write t b ^"[Ljava.nio.file.OpenOption;" (into-array java.nio.file.OpenOption []))
    (Files/move t p (into-array java.nio.file.CopyOption [StandardCopyOption/ATOMIC_MOVE]))))
(defn- marker [d n] (utf8 (str version-line " " d " " n "\n")))

(defn open-store! [root]
  (doseq [d ["cas" "ac" "tmp" "log"]]
    (Files/createDirectories (path root d) (into-array java.nio.file.attribute.FileAttribute [])))
  (let [v (read-bytes (path root "VERSION"))]
    (cond (nil? v) (publish! root (path root "VERSION") (utf8 (str version-line "\n")))
          (not= (String. ^bytes v StandardCharsets/UTF_8) (str version-line "\n"))
          (throw (ex-info (str root " is not a " version-line " store") {}))))
  root)

(defn- verified-get [root dir nm]
  (let [m (read-bytes (path root dir (str nm ".ok")))]
    (when m
      (let [[_ _ d n] (str/split (str/trim (String. ^bytes m StandardCharsets/UTF_8)) #" ")
            b (read-bytes (path root dir nm))]
        (when (or (nil? b) (not= d (sha256-bytes b)) (not= (parse-long n) (alength ^bytes b)))
          (throw (ex-info (str "corrupt cache entry " dir "/" nm) {})))
        b))))

(defn- put-entry! [root dir nm ^bytes b]
  (publish! root (path root dir nm) b)
  (publish! root (path root dir (str nm ".ok")) (marker (sha256-bytes b) (alength b))))

(defn compile-factory
  "endive's JIT over module: the whole-module cache in front (a hit loads its classes), and on a miss our endive
   build's per-function cache (vs.host.endive-fncache, -Dvs.endive.fncache) under it: functions whose key it holds are
   reused, the others compiled and stored"
  [module ^Cache cache]
  (let [f (fnc/dir-cache (fnc/root))
        b (.withCache (MachineFactoryCompiler/builder ^run.endive.wasm.WasmModule module) cache)]
    (let [factory (.compile (if f (.withFunctionCache b ^FunctionCache (:cache f)) b))]
      (when f (fnc/compiled! f)) ; the cache's store runs from here on, beside the program
      factory)))

(defn lookup
  "the cached artifact for key k (its action a), or nil on a miss. The manifest must be under k, carry k as its :key
   and carry a exactly (canonical EDN) — the re-key rule build-cas applies; the artifact blob is digest-verified."
  [root k a]
  (when-let [mb (verified-get root "ac" k)]
    (let [s (String. ^bytes mb StandardCharsets/UTF_8)
          d (second (re-find #"\"artifact\" \{:digest \"([0-9a-f]{64})\"" s))]
      (when-not (and d (str/includes? s (str ":key \"" k "\""))
                     (str/includes? s (str ":action " (canonical-edn (assoc a :inputs (vec (sort (:inputs a))))))))
        (throw (ex-info (str "manifest under " k " does not re-key") {})))
      (verified-get root "cas" d))))

(defn record! [root action ^bytes artifact]
  (let [k (action-key action)
        d (sha256-bytes artifact)
        _ (when-not (verified-get root "cas" d) (put-entry! root "cas" d artifact))
        m {:key k :action (assoc action :inputs (vec (sort (:inputs action)))) :unit :ns :exit 0
           :outputs {"artifact" {:digest d :size (alength artifact)}}}
        mt (utf8 (canonical-edn m))]
    (put-entry! root "ac" k mt)
    (Files/write (path root "log" "actions.log")
                 (utf8 (str (canonical-edn {:ms 0 :key k :unit :ns :exit 0 :manifest (sha256-bytes mt)}) "\n"))
                 ^"[Ljava.nio.file.OpenOption;" (into-array java.nio.file.OpenOption [java.nio.file.StandardOpenOption/CREATE
                                                       java.nio.file.StandardOpenOption/APPEND]))
    m))


;; ── determinism: endive's artifact container, normalized by this host before it is stored ────────────────────
;; endive packs the compiled machine as a jar (JarOutputStream) whose class bytes are stable, but two compiles of
;; the same module differ in (1) the `#<date>` comment java.util.Properties.store writes into
;; wasm-module.properties and (2) every entry's DOS mtime. normalize-artifact drops the comment lines (comments are
;; ignored by Properties.load) and rewrites the container in a canonical entry order — wasm-module.properties first
;; (where endive writes it), then the classes sorted by name: (3) our build emits classes in parallel and a function
;; cache hit hands them back in another order than a fresh compile (same class bytes, e.g. FuncGroup_0 before
;; Shaded), so endive's order is not a function of the module — STORED (no compressor
;; version in the bytes), mtime fixed at 1980-02-01T00:00 DOS (a month inside the DOS range, so no zone puts it before 1980 and the JDK
;; writes no UT extra field — 1980-01-01 did, zone-dependently), no extra fields, no zip
;; comment. endive reads the normalized bytes back through Cache.get on a hit.

(def ^:private fixed-mtime (java.time.LocalDateTime/of 1980 2 1 0 0 0))

(defn- strip-properties-comments ^bytes [^bytes b]
  (let [s (String. b StandardCharsets/ISO_8859_1)
        kept (remove #(str/starts-with? % "#") (str/split-lines s))]
    (.getBytes ^String (apply str (map #(str % "\n") kept)) StandardCharsets/ISO_8859_1)))

(defn normalize-artifact
  "endive's compiled-machine jar bytes → the canonical container (idempotent)"
  ^bytes [^bytes b]
  (let [entries (with-open [in (java.util.zip.ZipInputStream. (java.io.ByteArrayInputStream. b))]
                  (loop [acc []]
                    (if-let [e (.getNextEntry in)]
                      (let [nm (.getName e) body (.readAllBytes in)]
                        (recur (conj acc [nm (if (= nm "wasm-module.properties") (strip-properties-comments body) body)])))
                      (sort-by (fn [[nm _]] [(if (= nm "wasm-module.properties") 0 1) nm]) acc))))
        bo (java.io.ByteArrayOutputStream.)]
    (with-open [zo (java.util.zip.ZipOutputStream. bo)]
      (doseq [[^String nm ^bytes body] entries]
        (let [crc (doto (java.util.zip.CRC32.) (.update body))
              e (doto (java.util.zip.ZipEntry. nm)
                  (.setMethod java.util.zip.ZipEntry/STORED)
                  (.setSize (alength body)) (.setCompressedSize (alength body)) (.setCrc (.getValue crc))
                  (.setTimeLocal fixed-mtime))]
          (.putNextEntry zo e) (.write zo body) (.closeEntry zo))))
    (.toByteArray bo)))

;; ── the jar (1brc's vs_wasm_jar: META-INF/vs/caps.edn + <sister>/<ns>.<sister>.leg) ─────────────────────────

(defn jar-leg [^String jar leg]
  (with-open [z (ZipFile. jar)]
    (let [entry (fn [nm] (when-let [e (.getEntry z nm)] (with-open [in (.getInputStream z e)] (.readAllBytes in))))
          ^bytes cb (or (entry "META-INF/vs/caps.edn") (throw (ex-info "jar has no META-INF/vs/caps.edn" {})))
          caps (edn/read-string (String. cb StandardCharsets/UTF_8))
          legs (sort (keys (:caps caps)))
          leg (or leg (if (= 1 (count legs)) (first legs) (throw (ex-info (str "jar has legs " (vec legs) "; name one") {}))))
          nsn (first (sort (keys (:namespaces caps))))
          nm (str (name leg) "/" nsn "." (name leg) ".leg")]
      (when-not (contains? (:caps caps) leg) (throw (ex-info (str "jar has no leg " leg) {})))
      {:label (:label caps) :ns nsn :leg leg :world (get (:caps caps) leg)
       :module (or (entry nm) (throw (ex-info (str "jar has no entry " nm) {})))})))

(defn import-capability
  "the registry capability an import's module names: \"wasi:io/streams@0.2.0\" → \"wasi:io/streams\""
  [^String module]
  (let [i (.indexOf module "@")] (if (neg? i) module (subs module 0 i))))

(def preview1-caps
  "wasi_snapshot_preview1 function name -> the set of WASI 0.2 registry names the call lowers to
   (byte-for-byte the table in vs.toolchain.build-proof/preview1-caps)."
  {"args_get"            #{"wasi:cli/environment"}
   "args_sizes_get"      #{"wasi:cli/environment"}
   "environ_get"         #{"wasi:cli/environment"}
   "environ_sizes_get"   #{"wasi:cli/environment"}
   "clock_res_get"       #{"wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
   "clock_time_get"      #{"wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
   "random_get"          #{"wasi:random/random"}
   "proc_exit"           #{"wasi:cli/exit"}
   "poll_oneoff"         #{"wasi:io/poll" "wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"}
   "sched_yield"         #{"wasi:io/poll"}
   "fd_prestat_get"      #{"wasi:filesystem/preopens"}
   "fd_prestat_dir_name" #{"wasi:filesystem/preopens"}
   "fd_read"             #{"wasi:io/streams" "wasi:filesystem/types" "wasi:cli/stdin"}
   "fd_write"            #{"wasi:io/streams" "wasi:filesystem/types" "wasi:cli/stdout" "wasi:cli/stderr"}
   "fd_close"            #{}
   "fd_renumber"         #{}
   "fd_advise"           #{"wasi:filesystem/types"}
   "fd_allocate"         #{"wasi:filesystem/types"}
   "fd_datasync"         #{"wasi:filesystem/types"}
   "fd_fdstat_get"       #{"wasi:filesystem/types"}
   "fd_fdstat_set_flags" #{"wasi:filesystem/types"}
   "fd_filestat_get"     #{"wasi:filesystem/types"}
   "fd_filestat_set_size"  #{"wasi:filesystem/types"}
   "fd_filestat_set_times" #{"wasi:filesystem/types"}
   "fd_pread"            #{"wasi:filesystem/types"}
   "fd_pwrite"           #{"wasi:filesystem/types"}
   "fd_readdir"          #{"wasi:filesystem/types"}
   "fd_seek"             #{"wasi:filesystem/types"}
   "fd_sync"             #{"wasi:filesystem/types"}
   "fd_tell"             #{"wasi:filesystem/types"}
   "path_create_directory"   #{"wasi:filesystem/types"}
   "path_filestat_get"       #{"wasi:filesystem/types"}
   "path_filestat_set_times" #{"wasi:filesystem/types"}
   "path_link"           #{"wasi:filesystem/types"}
   "path_open"           #{"wasi:filesystem/types"}
   "path_readlink"       #{"wasi:filesystem/types"}
   "path_remove_directory" #{"wasi:filesystem/types"}
   "path_rename"         #{"wasi:filesystem/types"}
   "path_symlink"        #{"wasi:filesystem/types"}
   "path_unlink_file"    #{"wasi:filesystem/types"}
   "sock_accept"         #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_recv"           #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_recv_from"      #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_send"           #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_send_to"        #{"wasi:sockets/tcp" "wasi:sockets/udp"}
   "sock_shutdown"       #{"wasi:sockets/tcp" "wasi:sockets/udp"}})

(defn import-caps
  "the Layer-2 registry set one import reaches. :unknown if a preview1 name is not on the map."
  [module name]
  (if (= module "wasi_snapshot_preview1")
    (if (contains? preview1-caps name) (get preview1-caps name) :unknown)
    #{(import-capability module)}))

;; ── the run ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- host-fns-stub [module imports calls]
  (mapv (fn [im]
          (HostFunction. ^String (:module im) ^String (:name im)
                         (.getType (.typeSection module) (int (:type-idx im)))
                         (reify WasmFunctionHandle
                           (apply [_ _ args] (swap! calls conj [(:module im) (:name im)]) nil))))
        imports))

(defn- host-fns-wasi [imports ^WasiPreview1 wasi]
  (let [provided (into {} (map (fn [^ImportFunction hf] [[(.module hf) (.name hf)] hf])
                               (.toHostFunctions wasi)))]
    (mapv (fn [im]
            (or (get provided [(:module im) (:name im)])
                (throw (ex-info (str "no WASI binding for " (:module im) "/" (:name im)) {}))))
          imports)))

(defn run-jar
  "one run of jar's leg on endive through the JIT cache at cache-root.
   opts {:leg :policy :platform :input :run-export}"
  [jar cache-root opts]
  (let [root (open-store! cache-root)
        pf (or (:platform opts) "jvm-21")
        l (jar-leg jar (:leg opts))
        ^bytes mod-bytes (:module l)
        md (sha256-bytes mod-bytes)
        g (grant-shape (:world l) (:policy opts))
        action (jit-action md runtime pf g)
        k (action-key action)
        module (Parser/parse mod-bytes)
        isec (.importSection module)
        imports (mapv (fn [i] (let [imp (.getImport isec (int i))]
                                {:module (.module imp) :name (.name imp)
                                 :cap (import-capability (.module imp))
                                 :caps (import-caps (.module imp) (.name imp))
                                 :type-idx (when (instance? run.endive.wasm.types.FunctionImport imp)
                                             (.typeIndex ^run.endive.wasm.types.FunctionImport imp))}))
                      (range (.importCount isec)))
        gs (set g)]
    (doseq [im imports]
      (when (= :unknown (:caps im))
        (throw (ex-info (str "instantiation refused: " (:label l) " leg " (:leg l)
                             " unmapped import " (:module im) "/" (:name im))
                        {:code :unmapped-import :module (:module im) :name (:name im)}))))
    (let [over (first (mapcat (fn [im] (sort (remove gs (:caps im)))) imports))]
      (when over
        (throw (ex-info (str "instantiation refused: " (:label l) " leg " (:leg l) " imports " over
                             ", grant has " (pr-str g))
                        {:code :outside-grant :capability over :grant g}))))
    (let [state (atom {:cache nil :endive-key nil :artifact nil})
          cache (reify Cache
                  (get [_ ekey]
                    (let [b (lookup root k action)]
                      (swap! state assoc :endive-key ekey :cache (if b :hit :miss) :artifact b)
                      b))
                  (putIfAbsent [_ ekey b]
                    (let [nb (normalize-artifact b)]
                      (swap! state assoc :endive-key ekey :artifact nb)
                      (record! root action nb))))
          factory (compile-factory module cache)
          calls (atom [])
          stdout (ByteArrayOutputStream.)
          stderr (ByteArrayOutputStream.)
          wasi (when (:run-export opts)
                 (-> (WasiPreview1/builder)
                     (.withOptions (-> (WasiOptions/builder)
                                       (.withStdout stdout)
                                       (.withStderr stderr)
                                       .build))
                     .build))
          host-fns (if wasi (host-fns-wasi imports wasi) (host-fns-stub module imports calls))]
      (try
        (let [iv (-> (ImportValues/builder) (.withFunctions host-fns) (.build))
              inst (-> (Instance/builder module) (.withImportValues iv) (.withMachineFactory factory)
                           ;; guest memory on a byte[] (ByteArrayMemory): fib warm median 379 -> 197 ms vs endive's ByteBufferMemory
                           (.withMemoryFactory (reify java.util.function.Function (apply [_ l] (ByteArrayMemory. ^MemoryLimits l))))
                           (.withStart (nil? (:run-export opts))) (.build))
              esec (.exportSection module)
              exports (sort (map (fn [i] (.name (.getExport esec (int i)))) (range (.exportCount esec))))
              exit (atom 0)
              stdout-text (atom nil)]
          (when-let [export-name (:run-export opts)]
            (try
              (.apply (.export inst export-name) (long-array 0))
              (catch WasiExitException e
                (reset! exit (.exitCode e))))
            (reset! stdout-text (String. (.toByteArray stdout) StandardCharsets/UTF_8)))
          (let [out (str "module " md "\n"
                         "endive-key " (:endive-key @state) "\n"
                         (apply str (map (fn [im] (str "import " (:module im) " " (:name im) " -> " (:cap im) " granted\n")) imports))
                         "exports " (if (empty? exports) "none" (str/join " " exports)) "\n"
                         "machine " (.getName (class (.getMachine inst))) "\n"
                         "host-calls " (count @calls) "\n"
                         "input " (pr-str (:input opts)) "\n")
                ^bytes art (:artifact @state)]
            (cond-> {:label (:label l) :leg (:leg l) :key k :endive-key (:endive-key @state) :module-digest md :grant g
                     :cache (:cache @state) :artifact-digest (when art (sha256-bytes art)) :artifact-size (when art (alength art))
                     :machine (.getName (class (.getMachine inst))) :output out :output-digest (sha256-str out)}
              (:run-export opts) (assoc :stdout @stdout-text :exit @exit
                                        :stderr (String. (.toByteArray stderr) StandardCharsets/UTF_8)))))
        (finally
          (when wasi (.close ^WasiPreview1 wasi)))))))

(defn- usage [] (binding [*out* *err*] (println "usage: endive-jit <jar> --cache <dir> [--leg s] [--policy a,b] [--platform p] [--input s] [--receipt f] [--run-export name]")) (System/exit 2))

(defn -main [& args]
  (let [[jar & more] args
        opts (loop [[a b & r] more m {}]
               (cond (nil? a) m
                     (nil? b) (usage)
                     (= a "--cache") (recur r (assoc m :cache b))
                     (= a "--leg") (recur r (assoc m :leg (keyword b)))
                     (= a "--policy") (recur r (assoc m :policy (set (remove str/blank? (str/split b #",")))))
                     (= a "--platform") (recur r (assoc m :platform b))
                     (= a "--input") (recur r (assoc m :input b))
                     (= a "--receipt") (recur r (assoc m :receipt b))
                     (= a "--run-export") (recur r (assoc m :run-export b))
                     :else (usage)))]
    (when (or (nil? jar) (nil? (:cache opts))) (usage))
    (let [code (try
                 (let [r (run-jar jar (:cache opts) opts)]
                   (if (:run-export opts)
                     (do (print (or (:stdout r) "")) (flush)
                         (when (and (:exit r) (not (zero? (:exit r))))
                           (binding [*out* *err*] (println (str "endive-jit: exit " (:exit r))))))
                     (print (:output r)))
                   (flush)
                   (when (:receipt opts) (spit (:receipt opts) (str (pr-str (dissoc r :output)) "\n")))
                   (binding [*out* *err*] (println (str "endive-jit: " (name (:cache r)) " " (:key r))))
                   (if (and (:run-export opts) (:exit r) (not (zero? (:exit r)))) (:exit r) 0))
                 (catch clojure.lang.ExceptionInfo e
                   (binding [*out* *err*] (println (str "endive-jit: " (ex-message e))))
                   (if (= :outside-grant (:code (ex-data e))) 3 1)))]
      (shutdown-agents)
      (System/exit code))))
