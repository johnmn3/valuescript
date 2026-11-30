(ns vs.host.endive-jit
  "The JVM runner (Bazel build-out IMPL-PLAN §3.7 'Runners', §5 W7-B): runs one leg of a vs_wasm_jar on endive
   (run.endive, the Chicory successor; consumed from Maven Central at 1.2.0, never patched) through endive's JIT
   (run.endive.compiler.MachineFactoryCompiler), with the JIT's output cached in the build-cas tier-2 layout.

     clojure -M:endive-jit <jar> --cache <dir> [--leg <sister>] [--policy cap,cap,…] [--platform <p>] [--input <s>]
                                 [--receipt <out.edn>]

   THE JIT CACHE. endive's compiler takes a run.endive.compiler.Cache (get / putIfAbsent of the compiled machine's
   class bytes). This runner's Cache stores those bytes under the §3.7 key — (module digest, runtime+version,
   target platform, grant shape) — written as the §3.3 action key of vs.toolchain.build-jit/jit-action, so the
   key, the manifest and the markers are byte-for-byte what vs.toolchain.build-cas reads (cas/<digest> + .ok,
   ac/<key> + .ok, log/actions.log, VERSION). endive's own key (sha-256 of the module) is reported beside it.
   A run whose key is present is a HIT: endive loads the cached machine and compiles nothing. What is stored is
   normalize-artifact of endive's bytes (see there), so build-twice digests are equal (IMPL-PLAN §7).

   THE GRANT. The leg's world is its META-INF/vs/caps.edn :caps set (1brc's manifest, consumed as packed);
   the grant is world ∩ --policy. Every import's capability (its module name without @version) must be in the
   grant, else instantiation is refused naming the capability (exit 3) — no host function is bound for an
   ungranted import.

   OUTPUT. A deterministic transcript (module digest, endive key, each import bound, the exports and what each
   nullary export returned) on stdout, and an EDN receipt (--receipt): {:label :leg :key :endive-key
   :module-digest :grant :cache :artifact-digest :artifact-size :output :output-digest :machine}.
   Exit 0 · 2 usage · 3 refused (outside grant) · 1 any other failure."
  (:require [clojure.edn :as edn]
            [clojure.string :as str])
  (:import [java.io File]
           [java.nio.charset StandardCharsets]
           [java.nio.file Files Path StandardCopyOption]
           [java.security MessageDigest]
           [java.util.zip ZipFile]
           [run.endive.compiler Cache MachineFactoryCompiler]
           [run.endive.runtime HostFunction ImportValues Instance WasmFunctionHandle]
           [run.endive.wasm Parser]))

(set! *warn-on-reflection* true)

(def runtime {:id "endive" :version "1.2.0"})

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
;; ignored by Properties.load) and rewrites the container with entries in endive's order, STORED (no compressor
;; version in the bytes), mtime fixed at 1980-02-01T00:00 DOS (a month inside the DOS range, so no zone puts it before 1980 and the JDK
;; writes no UT extra field — 1980-01-01 did, zone-dependently), no extra fields, no zip
;; comment. endive is not patched: it reads the normalized bytes back through Cache.get on a hit.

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
                      acc)))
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

;; ── the run ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn run-jar
  "one run of jar's leg on endive through the JIT cache at cache-root. opts {:leg :policy :platform :input}"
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
                                {:module (.module imp) :name (.name imp) :cap (import-capability (.module imp))
                                 :type-idx (when (instance? run.endive.wasm.types.FunctionImport imp)
                                             (.typeIndex ^run.endive.wasm.types.FunctionImport imp))}))
                      (range (.importCount isec)))
        gs (set g)
        over (first (remove gs (map :cap imports)))]
    (when over
      (throw (ex-info (str "instantiation refused: " (:label l) " leg " (:leg l) " imports " over
                           ", grant has " (pr-str g))
                      {:code :outside-grant :capability over :grant g})))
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
          factory (-> (MachineFactoryCompiler/builder module) (.withCache cache) (.compile))
          calls (atom [])
          host-fns (mapv (fn [im]
                           (HostFunction. ^String (:module im) ^String (:name im)
                                          (.getType (.typeSection module) (int (:type-idx im)))
                                          (reify WasmFunctionHandle
                                            (apply [_ _ args] (swap! calls conj [(:module im) (:name im)]) nil))))
                         imports)
          iv (-> (ImportValues/builder) (.withFunctions host-fns) (.build))
          inst (-> (Instance/builder module) (.withImportValues iv) (.withMachineFactory factory) (.build))
          esec (.exportSection module)
          exports (sort (map (fn [i] (.name (.getExport esec (int i)))) (range (.exportCount esec))))
          out (str "module " md "\n"
                   "endive-key " (:endive-key @state) "\n"
                   (apply str (map (fn [im] (str "import " (:module im) " " (:name im) " -> " (:cap im) " granted\n")) imports))
                   "exports " (if (empty? exports) "none" (str/join " " exports)) "\n"
                   "machine " (.getName (class (.getMachine inst))) "\n"
                   "host-calls " (count @calls) "\n"
                   "input " (pr-str (:input opts)) "\n")
          ^bytes art (:artifact @state)]
      {:label (:label l) :leg (:leg l) :key k :endive-key (:endive-key @state) :module-digest md :grant g
       :cache (:cache @state) :artifact-digest (when art (sha256-bytes art)) :artifact-size (when art (alength art))
       :machine (.getName (class (.getMachine inst))) :output out :output-digest (sha256-str out)})))

(defn- usage [] (binding [*out* *err*] (println "usage: endive-jit <jar> --cache <dir> [--leg s] [--policy a,b] [--platform p] [--input s] [--receipt f]")) (System/exit 2))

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
                     :else (usage)))]
    (when (or (nil? jar) (nil? (:cache opts))) (usage))
    (let [code (try
                 (let [r (run-jar jar (:cache opts) opts)]
                   (print (:output r)) (flush)
                   (when (:receipt opts) (spit (:receipt opts) (str (pr-str (dissoc r :output)) "\n")))
                   (binding [*out* *err*] (println (str "endive-jit: " (name (:cache r)) " " (:key r))))
                   0)
                 (catch clojure.lang.ExceptionInfo e
                   (binding [*out* *err*] (println (str "endive-jit: " (ex-message e))))
                   (if (= :outside-grant (:code (ex-data e))) 3 1)))]
      (shutdown-agents)
      (System/exit code))))
