(ns vs.host.endive-uber
  "THE APP JAR BUILDER (docs/release/DISTRIBUTION.md, R4 shape c): one runnable jar from a vs_wasm_jar.
     clojure -M:endive-uber <in.jar> <out.jar>
   `in.jar` is what toolchain/dist.vs packs (META-INF/vs/caps.edn and the leg). `out.jar` adds vs.host.endive-app
   AOT-compiled (direct-linked, with the runner it requires) and every class and resource of this alias's classpath
   jars (Clojure, Endive, ASM). Signature files and the other jars' manifests are dropped, the first copy of a name
   wins, and the manifest's Main-Class is vs.host.endive_app. So `java -jar out.jar` runs the leg with no Clojure CLI.
   Exit 0 written · 1 failed · 2 usage."
  (:require [clojure.java.io :as io]
            [clojure.string :as str])
  (:import [java.io File FileOutputStream]
           [java.nio.file Files]
           [java.util.jar Attributes$Name JarEntry JarFile JarOutputStream Manifest]
           [java.util.zip ZipEntry ZipFile]))

(set! *warn-on-reflection* true)

(defn- skip? [^String n]
  (or (= n "META-INF/MANIFEST.MF")
      (and (str/starts-with? n "META-INF/")
           (re-find #"\.(SF|RSA|DSA|EC)$|INDEX\.LIST$" n))
      (str/ends-with? n "/")))

(defn- put! [^JarOutputStream out seen ^String n ^bytes b]
  (when-not (or (skip? n) (contains? @seen n))
    (swap! seen conj n)
    (.putNextEntry out (doto (JarEntry. n) (.setTime 0)))
    (.write out b)
    (.closeEntry out)))

(defn- zip-into! [out seen ^String jar]
  (with-open [z (ZipFile. jar)]
    (doseq [^ZipEntry e (enumeration-seq (.entries z))]
      (with-open [in (.getInputStream z e)] (put! out seen (.getName e) (.readAllBytes in))))))

(defn- dir-into! [out seen ^File root]
  (let [base (.length (str (.getPath root) "/"))]
    (doseq [^File f (sort-by #(.getPath ^File %) (file-seq root)) :when (.isFile f)]
      (put! out seen (str/replace (subs (.getPath f) base) File/separatorChar \/) (Files/readAllBytes (.toPath f))))))

(defn -main [& [in out :as args]]
  (when-not (= 2 (count args))
    (binding [*out* *err*] (println "usage: clojure -M:endive-uber <in.jar> <out.jar>")) (System/exit 2))
  (let [classes (.toFile (Files/createTempDirectory "endive-uber" (make-array java.nio.file.attribute.FileAttribute 0)))
        tmp (File. (str out ".tmp"))]
    (try
      (binding [*compile-path* (.getPath classes)
                *compiler-options* {:direct-linking true}]
        (compile 'vs.host.endive-app))
      (let [mf (doto (Manifest.)
                 (-> .getMainAttributes (.put Attributes$Name/MANIFEST_VERSION "1.0"))
                 (-> .getMainAttributes (.put Attributes$Name/MAIN_CLASS "vs.host.endive_app")))
            seen (atom #{})]
        (with-open [o (JarOutputStream. (FileOutputStream. tmp) mf)]
          (zip-into! o seen in)                     ; the leg and caps.edn first
          (dir-into! o seen classes)                ; the AOT classes (the runner's too)
          (doseq [^String p (str/split (System/getProperty "java.class.path") (re-pattern File/pathSeparator))
                  :when (str/ends-with? p ".jar")]
            (zip-into! o seen p)))
        (when-not (.renameTo tmp (File. ^String out)) (throw (ex-info (str "cannot write " out) {})))
        (println (str "endive-uber: " out " " (.length (File. ^String out)) " B, " (count @seen) " entries")))
      (shutdown-agents)
      (System/exit 0)
      (catch Exception e
        (binding [*out* *err*] (println (str "endive-uber: FAIL " (ex-message e))))
        (.delete tmp)
        (System/exit 1)))))
