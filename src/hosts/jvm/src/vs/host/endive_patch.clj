(ns vs.host.endive-patch
  "Our endive build: endive 1.2.0's compiler module (github.com/bytecodealliance/endive, tag 1.2.0) with the patch
   series in src/hosts/jvm/endive-patch/ applied, compiled with this JDK's javac and packed into a reproducible jar. The
   runtime, wasm and wasi modules stay endive 1.2.0 from Maven Central; only run.endive/compiler is ours. The build
   needs only what the box has: git, this JDK and the Maven jars clojure resolves for the :endive-patch alias.

     cd src/hosts/jvm
     clojure -M:endive-patch prepare <dir>          clone the 1.2.0 tag into <dir> (absent), check the tag's commit, apply the series
     clojure -M:endive-patch build <dir> [<jar>]    compile <dir>/compiler and pack <jar> (default: the jar deps.edn names)
     clojure -M:endive-patch check <dir> [<jar>]    build into memory and compare with <jar>: exit 0 when byte-identical

   The jar is reproducible: entries sorted, every time 1980-02-01 00:00, a fixed manifest, endive's LICENSE and NOTICE."
  (:require [clojure.java.io :as io]
            [clojure.string :as str])
  (:import [java.io ByteArrayOutputStream File]
           [java.nio.file Files Path]
           [java.security MessageDigest]
           [java.util.jar JarEntry JarOutputStream]
           [javax.tools ToolProvider]))

(set! *warn-on-reflection* true)

(def repo "https://github.com/bytecodealliance/endive.git")
(def tag "1.2.0")
(def tag-commit "9e7aee0e645c8e5bef3e5cee329f848e0062af07")
(def series-dir "endive-patch")
;; our build's version: endive-patch/VERSION is its one source. The jar's manifest carries it (Implementation-Version),
;; vs.host.endive-jit reads it back from the jar it loaded, vs.toolchain.build-jit from VERSION; both key on it
(def version (str/trim (slurp (io/file series-dir "VERSION"))))
(def default-jar (str series-dir "/compiler-" version ".jar"))

(defn- sh!
  "run argv (in dir), inheriting stdout/stderr; throw unless it exits 0"
  [dir & argv]
  (let [p (-> (ProcessBuilder. ^java.util.List (vec argv)) (.directory (io/file dir)) (.inheritIO) (.start))
        code (.waitFor p)]
    (when-not (zero? code) (throw (ex-info (str (str/join " " argv) ": exit " code) {})))))

(defn- sh-out [dir & argv]
  (let [p (-> (ProcessBuilder. ^java.util.List (vec argv)) (.directory (io/file dir)) (.start))
        out (slurp (.getInputStream p))]
    (.waitFor p)
    (str/trim out)))

(defn series
  "the patch files, in order"
  []
  (->> (.listFiles (io/file series-dir)) (filter (fn [^File f] (str/ends-with? (.getName f) ".patch")))
       (sort-by (fn [^File f] (.getName f))) (mapv (fn [^File f] (.getAbsolutePath f)))))

(defn prepare! [dir]
  (when (.exists (io/file dir)) (throw (ex-info (str dir " exists: prepare clones into a new directory") {})))
  (sh! "." "git" "clone" "--quiet" "--depth" "1" "--branch" tag repo dir)
  (let [head (sh-out dir "git" "rev-parse" "HEAD")]
    (when (not= head tag-commit) (throw (ex-info (str "tag " tag " is " head ", expected " tag-commit) {}))))
  (doseq [p (series)] (sh! dir "git" "apply" "--whitespace=nowarn" p))
  (println (str "endive-patch: " dir " is endive " tag " (" tag-commit ") with " (count (series)) " patch(es) applied")))

(defn- module-path
  "the jars javac needs (endive runtime and wasm, ASM), from this JVM's classpath"
  []
  (let [cp (str/split (System/getProperty "java.class.path") (re-pattern File/pathSeparator))
        want #"/(runtime|wasm)-1\.2\.0\.jar$|/asm(-commons|-util|-tree|-analysis)?-9\.11\.1\.jar$"]
    (str/join File/pathSeparator (filter #(re-find want %) cp))))

(defn- java-sources [dir]
  (->> (file-seq (io/file dir "compiler/src/main/java")) (filter (fn [^File f] (str/ends-with? (.getName f) ".java")))
       (map (fn [^File f] (.getPath f))) sort vec))

(defn- compile! [dir ^File classes]
  (let [javac (ToolProvider/getSystemJavaCompiler)
        args (into ["--release" "11" "-nowarn" "-Xlint:none" "-encoding" "UTF-8"
                    "--module-path" (module-path) "-d" (.getPath classes)]
                   (java-sources dir))
        code (.run javac nil nil nil ^"[Ljava.lang.String;" (into-array String args))]
    (when-not (zero? code) (throw (ex-info (str "javac: exit " code) {})))))

(def ^:private epoch (.getTime (.parse (java.text.SimpleDateFormat. "yyyy-MM-dd HH:mm") "1980-02-01 00:00")))

(defn- jar-bytes ^bytes [dir ^File classes]
  (let [root (.toPath classes)
        files (->> (file-seq classes) (filter (fn [^File f] (.isFile f)))
                   (map (fn [^File f] [(str/replace (str (.relativize root (.toPath f))) File/separator "/") f]))
                   (sort-by first))
        manifest (str "Manifest-Version: 1.0\r\nCreated-By: vs.host.endive-patch\r\nImplementation-Title: run.endive/compiler\r\n"
                      "Implementation-Version: " version "\r\n\r\n")
        extra [["META-INF/LICENSE" (io/file dir "LICENSE")] ["META-INF/NOTICE" (io/file dir "NOTICE")]]
        bout (ByteArrayOutputStream.)]
    (with-open [jo (JarOutputStream. bout)]
      (let [put (fn [^String name ^bytes b]
                  (let [e (JarEntry. name)] (.setTime e epoch) (.putNextEntry jo e) (.write jo b) (.closeEntry jo)))]
        (put "META-INF/MANIFEST.MF" (.getBytes manifest "UTF-8"))
        (doseq [[n ^File f] (concat extra files)] (put n (Files/readAllBytes (.toPath f))))))
    (.toByteArray bout)))

(defn- build-bytes ^bytes [dir]
  (let [classes (.toFile (Files/createTempDirectory "endive-patch-classes" (into-array java.nio.file.attribute.FileAttribute [])))]
    (try (compile! dir classes) (jar-bytes dir classes)
         (finally (doseq [^File f (reverse (file-seq classes))] (.delete f))))))

(defn- sha256 [^bytes b] (apply str (map #(format "%02x" (bit-and (int %) 0xff)) (.digest (MessageDigest/getInstance "SHA-256") b))))

(defn -main [& [cmd dir jar]]
  (let [jar (or jar default-jar)
        code (case cmd
               "prepare" (do (prepare! dir) 0)
               "build" (let [b (build-bytes dir)]
                         (Files/write (Path/of ^String jar (into-array String [])) b ^"[Ljava.nio.file.OpenOption;" (into-array java.nio.file.OpenOption []))
                         (println (str "endive-patch: wrote " jar " (" (alength b) " bytes, sha256 " (sha256 b) ")")) 0)
               "check" (let [b (build-bytes dir) have (Files/readAllBytes (Path/of ^String jar (into-array String [])))]
                         (if (java.util.Arrays/equals b have)
                           (do (println (str "endive-patch: PASS " jar " is byte-identical to a fresh build (sha256 " (sha256 b) ")")) 0)
                           (do (println (str "endive-patch: FAIL " jar " (sha256 " (sha256 have) ") differs from a fresh build (sha256 " (sha256 b) ")")) 1)))
               (do (println "usage: clojure -M:endive-patch prepare|build|check <dir> [<jar>]") 2))]
    (shutdown-agents)
    (System/exit code)))
