(ns vs.host.boot
  "The hosts' launcher with THE PRE-CACHE: a host runs from Clojure classes compiled ahead of time, packed in a jar that
   a JDK AOT cache (JEP 483/514) maps at JVM start, instead of compiling its source and loading every class at each start.

     clojure -M:<alias>  →  java -XX:AOTCache=.work/host/<alias>.aot … -m vs.host.boot [--also <ns>]… <host ns> [args…]

   Three caches, each filled by the first run that finds it missing or out of date (the pre-cache event), each written
   to a private path and renamed into place, so a concurrent run never reads half of one:
   1. CLASSES  .work/classes ($VS_HOST_CLASSES): the host namespaces compiled — a run whose target has no class, or that
      loads a namespace whose source is newer than its class, compiles them.
   2. JAR      .work/host/host.jar ($VS_HOST_JAR): those classes packed; the alias puts it FIRST on the classpath and
      src/ (the local dep vs/host-src) after the Maven jars, so Clojure's load takes a class from the jar unless the
      source is newer. Rebuilt whenever a class is newer than it.
   3. AOT      the file the alias names with -XX:AOTCache: the JVM's archive of every class loaded by requiring the host
      namespaces (JDK, Clojure, endive, ours). Trained by a child JVM with the same options over the classpath's leading
      run of jars (the JVM archives jars only; the src/ directory after them is outside the archived prefix, so it
      does not void the cache); a stamp beside it (JVM version, that classpath, the jar's size and time) retrains it
      when any of those changes. With no usable cache the JVM starts without one (AOTMode auto), so a run never fails
      for want of it.
   4. LAUNCH   .work/host/<alias>.args: this JVM's command as a java argument file, so `java @.work/host/<alias>.args
      [args…]` (from src/hosts/jvm) starts the alias without the clojure script; written by a run through the script
      when missing or when deps.edn or src/deps.edn changed (its -Dvs.host.launch stamp); a run launched from an
      out-of-date file goes through the clojure script instead, which writes it again.
   Then the namespace's -main. It decides nothing a program means."
  (:require [clojure.java.io :as io] [clojure.string :as str])
  (:import [java.nio.file Files StandardCopyOption CopyOption]
           [java.lang ProcessHandle ProcessBuilder$Redirect]
           [java.lang.management ManagementFactory]
           [java.util.jar JarOutputStream JarEntry]))

(defn classes-dir ^java.io.File [] (io/file (or (System/getenv "VS_HOST_CLASSES") ".work/classes")))
(defn host-jar ^java.io.File [] (io/file (or (System/getenv "VS_HOST_JAR") ".work/host/host.jar")))

(defn- tmp-of ^java.io.File [^java.io.File f] (io/file (str (.getPath f) ".tmp-" (.pid (ProcessHandle/current)))))

(defn- move! [^java.io.File from ^java.io.File to]
  (Files/move (.toPath from) (.toPath to) (into-array CopyOption [StandardCopyOption/ATOMIC_MOVE StandardCopyOption/REPLACE_EXISTING])))

(defn- init-class ^java.io.File [dir ns-sym]
  (io/file dir (str (.replace (clojure.lang.Compiler/munge (str ns-sym)) "." "/") "__init.class")))

(defn- outdated-classes
  "the pre-cached namespaces whose source is newer than their class (Clojure would compile those from source again)"
  []
  (let [dir (classes-dir) base (.toPath dir)]
    (for [^java.io.File c (file-seq dir)
          :let [rel (str (.relativize base (.toPath c)))]
          :when (.endsWith rel "__init.class")
          :let [src (io/file "src" (str (subs rel 0 (- (count rel) (count "__init.class"))) ".clj"))]
          :when (and (.exists src) (> (.lastModified src) (.lastModified c)))]
      rel)))

(defn stale?
  "is ns-sym not pre-cached yet?"
  [ns-sym]
  (not (.exists (init-class (classes-dir) ns-sym))))

(defn precompile!
  "compile the namespaces in ns-syms (and the host namespaces they load from source) into a private directory, then
   rename every class file into the classes directory -> the number of class files placed"
  [ns-syms]
  (let [dir (classes-dir) tmp (tmp-of dir)]
    (.mkdirs tmp) (.mkdirs dir)
    (binding [*compile-path* (.getPath tmp) *compile-files* true]
      (doseq [n ns-syms] (load (str "/" (.replace (clojure.lang.Compiler/munge (str n)) "." "/")))))
    (let [base (.toPath tmp)
          files (filter (fn [^java.io.File f] (.isFile f)) (file-seq tmp))]
      (doseq [^java.io.File f files]
        (let [dst (.toFile (.resolve (.toPath dir) (.relativize base (.toPath f))))]
          (.mkdirs (.getParentFile dst))
          (move! f dst)))
      (doseq [^java.io.File f (reverse (file-seq tmp))] (.delete f))
      (count files))))

(defn- class-files [] (filter (fn [^java.io.File f] (.isFile f)) (file-seq (classes-dir))))

(defn jar-stale? []
  (let [j (host-jar)]
    (or (not (.exists j)) (some (fn [^java.io.File f] (> (.lastModified f) (.lastModified j))) (class-files)))))

(defn pack-jar!
  "the classes directory -> the host jar (entries sorted, each stamped with its class file's time, which Clojure's load
   compares with the source's) -> the number of entries"
  []
  (let [j (host-jar) tmp (tmp-of j) base (.toPath (classes-dir))
        files (sort-by str (class-files))]
    (.mkdirs (.getParentFile j))
    (with-open [out (JarOutputStream. (io/output-stream tmp))]
      (doseq [^java.io.File f files]
        (let [e (doto (JarEntry. (str/replace (str (.relativize base (.toPath f))) java.io.File/separator "/"))
                  (.setTime (.lastModified f)))]
          (.putNextEntry out e) (io/copy f out) (.closeEntry out))))
    (move! tmp j)
    (count files)))

;; ── the AOT cache ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- jvm-args [] (vec (.getInputArguments (ManagementFactory/getRuntimeMXBean))))

(defn aot-file
  "the cache this JVM was started with: the alias names it twice, -XX:AOTCache=<f> for the JVM and -Dvs.host.aot=<f>
   for this launcher (reading a system property costs nothing; the JVM's input arguments need java.management, ~50 ms
   of class loading on every start); nil when there is none"
  ^java.io.File []
  (if-let [p (System/getProperty "vs.host.aot")] (io/file p)
   (some #(when (str/starts-with? % "-XX:AOTCache=") (io/file (subs % (count "-XX:AOTCache=")))) (jvm-args))))

(defn- archived-classpath
  "the leading run of jar entries of this JVM's classpath — what the cache archives (the JVM refuses a non-empty
   directory inside the archived classpath)"
  []
  (str/join java.io.File/pathSeparator
            (take-while #(str/ends-with? % ".jar") (str/split (System/getProperty "java.class.path") #":"))))

(defn- aot-stamp [nss]
  (let [j (host-jar)]
    ;; one line per field, joined (pr-str of a map costs a cold JVM ~15 ms)
    (str/join "\n" [(System/getProperty "java.vm.version") (archived-classpath)
                     (.length j) (.lastModified j) (str/join " " (sort (map str nss)))
             ;; the JVM options come from deps.edn: its size and time stand for them (no java.management on a cached run)
                     (let [d (io/file "deps.edn")] (str (.length d) " " (.lastModified d)))])))

(defn- stamp-file ^java.io.File [^java.io.File aot] (io/file (str (.getPath aot) ".stamp")))

(defn aot-stale? [^java.io.File aot nss]
  (let [s (stamp-file aot)]
    (or (not (.exists aot)) (not (.exists s)) (not= (slurp s) (aot-stamp nss)))))

(defn train-aot!
  "a child JVM with this one's options over the archived classpath requires nss and writes the cache at exit
   (-XX:AOTCacheOutput); its output goes to <cache>.train.log -> the child's exit status"
  [^java.io.File aot nss]
  (let [tmp (tmp-of aot)
        java (str (System/getProperty "java.home") "/bin/java")
        opts (remove #(or (str/starts-with? % "-XX:AOTCache") (str/starts-with? % "-XX:AOTMode")) (jvm-args))
        expr (str "(do (require " (str/join " " (map #(str "'" %) nss)) ")"
                  ;; a namespace may name a training workload (aot-train) so the cache archives what a run loads
                  " (doseq [n '[" (str/join " " nss) "]] (when-let [t (ns-resolve n 'aot-train)] (t)))"
                  ;; two JDK paths every run takes that the training would miss: Clojure's load reads a source file's time
                  ;; through a file: URL connection (MIME table, date formats: ~50 classes), and System/exit logs the exit
                  ;; through System.Logger (~20 classes)
                  " (.getLastModified (.openConnection (.toURL (java.io.File. \"deps.edn\"))))"
                  " (.isLoggable (System/getLogger \"java.lang.Runtime\") java.lang.System$Logger$Level/DEBUG)"
                  " (shutdown-agents))")
        cmd (concat [java] opts [(str "-XX:AOTCacheOutput=" (.getPath tmp)) "-cp" (archived-classpath) "clojure.main" "-e" expr])
        log (io/file (str (.getPath aot) ".train.log"))
        p (-> (ProcessBuilder. ^java.util.List (vec cmd))
              (.redirectErrorStream true) (.redirectOutput (ProcessBuilder$Redirect/to log)) (.start))
        rc (.waitFor p)]
    (if (and (zero? rc) (.exists tmp))
      (do (move! tmp aot) (spit (stamp-file aot) (aot-stamp nss)))
      (.delete tmp))
    rc))

(defn- note [fmt & xs] (binding [*out* *err*] (println (apply format (str "vs.host.boot: " fmt) xs))))

(defn- ms [t0] (/ (- (System/nanoTime) t0) 1e6))

(defn- refresh!
  "the slow path: compile, pack and train whatever is missing or out of date, as the first run does"
  [all]
  (do
    (when-not (some stale? all) (doseq [n all] (require n)))
    (when-let [todo (if (some stale? all)
                      all
                      (let [outdated (set (outdated-classes))]
                        (seq (filter #(contains? outdated (str (.relativize (.toPath (classes-dir)) (.toPath (init-class (classes-dir) %)))))
                                     (loaded-libs)))))]
      (let [t0 (System/nanoTime) n (precompile! todo)]
        (note "pre-cached %s (%d class files, %.0f ms) in %s" (str/join " " todo) n (ms t0) (.getPath (classes-dir)))))
    (when (jar-stale?)
      (let [t0 (System/nanoTime) n (pack-jar!)]
        (note "packed %d classes into %s (%.0f ms)" n (.getPath (host-jar)) (ms t0))))
    (when-let [aot (aot-file)]
      (when (aot-stale? aot all)
        (let [t0 (System/nanoTime) rc (train-aot! aot all)]
          (if (zero? rc)
            (note "AOT cache %s trained (%d bytes, %.0f ms)" (.getPath aot) (.length aot) (ms t0))
            (note "AOT cache %s NOT trained (child exit %d, see %s.train.log); this run and the next go without it"
                  (.getPath aot) rc (.getPath aot))))))
    nil))

(defn- newest-source ^long []
  (reduce max 0 (map (fn [^java.io.File f] (.lastModified f)) (filter (fn [^java.io.File f] (.isFile f)) (file-seq (io/file "src"))))))

(defn cached?
  "the fast path's test, a handful of stats and one small read: every namespace pre-cached, the jar newer than every
   source, and the AOT cache (when the alias names one) stamped for this JVM, classpath, jar and deps.edn"
  [all]
  (let [j (host-jar)]
    (and (.exists j) (not-any? stale? all) (< (newest-source) (.lastModified j))
         (if-let [aot (aot-file)] (not (aot-stale? aot all)) true))))

;; ── the launch file: java @.work/host/<alias>.args, no clojure script ─────────────────────────────────────────────

(defn- alias-name
  "the alias this JVM runs: its AOT cache's file name without .aot (deps.edn names each alias's cache after it)"
  []
  (when-let [a (aot-file)] (let [n (.getName a)] (when (str/ends-with? n ".aot") (subs n 0 (- (count n) 4))))))

(defn launch-file ^java.io.File [alias] (io/file (.getParentFile (host-jar)) (str alias ".args")))

(defn- launch-stamp
  "what the launch file's classpath and options come from: deps.edn (aliases, deps) and src/deps.edn, size and time"
  []
  (str/join ";" (for [f ["deps.edn" "src/deps.edn"] :let [d (io/file f)]] (str f ":" (.length d) ":" (.lastModified d)))))

(defn- quote-arg [^String s] (str "\"" (-> s (str/replace "\\" "\\\\") (str/replace "\"" "\\\"")) "\""))

(defn- launch-file-fresh? [^java.io.File f stamp]
  (and (.exists f)
       (some #(= % (quote-arg (str "-Dvs.host.launch=" stamp))) (str/split-lines (slurp f)))))

(defn write-launch-file!
  "this JVM's command (its options, classpath, clojure.main -m vs.host.boot and boot's own arguments) as a java
   argument file, stamped (-Dvs.host.launch) with deps.edn's and src/deps.edn's size and time; written when missing
   or stamped otherwise -> the file written, or nil"
  [alias boot-args]
  (let [f (launch-file alias) stamp (launch-stamp)]
    (when-not (launch-file-fresh? f stamp)
      (let [opts (remove #(str/starts-with? % "-Dvs.host.launch=") (jvm-args))
            lines (concat opts [(str "-Dvs.host.launch=" stamp) "-cp" (System/getProperty "java.class.path")
                                "clojure.main" "-m" "vs.host.boot"] boot-args)
            tmp (tmp-of f)]
        (.mkdirs (.getParentFile f))
        (spit tmp (str (str/join "\n" (map quote-arg lines)) "\n"))
        (move! tmp f)
        f))))

(defn- relaunch!
  "the launch file is out of date (deps.edn or src/deps.edn changed since it was written): run this command through
   the clojure script instead (the alias supplies boot's own arguments; argv is the program's), which computes the
   classpath again and writes a new launch file -> its exit status"
  [alias argv]
  (let [p (-> (ProcessBuilder. ^java.util.List (vec (concat ["clojure" (str "-M:" alias)] argv))) (.inheritIO) (.start))]
    (.waitFor p)))

(defn -main
  "[--also <ns>]… <ns> [args…]: --also names a namespace the target loads at run time (requiring-resolve), pre-cached
   with it. Launched by the clojure script, it writes the alias's launch file when missing or out of date; launched
   from that file (java @.work/host/<alias>.args …) whose stamp no longer matches, it runs the command through the
   clojure script instead (which writes the file again) and exits with its status."
  [& argv]
  (let [[also [target & args]] (loop [also [] [a b & more :as v] argv]
                                 (if (= a "--also") (recur (conj also (symbol b)) more) [also v]))
        ns-sym (symbol target)
        all (conj also ns-sym (quote vs.host.boot))
        launched (System/getProperty "vs.host.launch")
        alias (alias-name)]
    (when (and launched alias (not= launched (launch-stamp)))
      (note "launch file %s is out of date (deps.edn changed); running through the clojure script" (.getPath (launch-file alias)))
      (System/exit (relaunch! alias args)))
    (let [t0 (System/nanoTime) at-main (- (System/currentTimeMillis) (.toEpochMilli ^java.time.Instant (.get (.startInstant (.info (ProcessHandle/current))))))
          fast (cached? all) t1 (System/nanoTime)]
      (if fast (doseq [n all] (require n)) (refresh! all))
      (when (and alias (not launched))
        (when-let [f (write-launch-file! alias (take (- (count argv) (count args)) argv))]
          (note "launch file %s written: java @%s <args> starts this alias without the clojure script" (.getPath f) (.getPath f))))
      (when (System/getenv "VS_BOOT_TRACE")
        (note "trace: process start -> boot main %d ms, cache checks %.1f ms (%s), require %.1f ms%s"
              at-main (/ (- t1 t0) 1e6) (if fast "fast path" "refreshed") (ms t1) (if launched ", launched from the launch file" ""))))
    (apply (requiring-resolve (symbol target "-main")) args)))
