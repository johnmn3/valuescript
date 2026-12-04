(ns vs.host.endive-fncache-bench
  "Track A's per-function compile cache bench: ONE compile (and run) of a leg on endive's JIT in this fresh JVM, as a
   runner does it, printing one EDN line. Run it on the stock jar (run.endive/compiler 1.2.0) or on our endive build
   (src/hosts/jvm/endive-patch/) and alternate the processes.

     java -Xss64m -cp <classpath> clojure.main -m vs.host.endive-fncache-bench <leg.wasm> [--blob <f>] [--fn <dir>]
                                                                               [--save-blob <f>] [--no-run]

   --blob <f>       a whole-module hit: endive's Cache returns f's bytes (written by --save-blob)
   --fn <dir>       our build only: the per-function cache over <dir> (read and filled)
   --save-blob <f>  write the whole-module blob endive's Cache was given (a miss)
   --per-class <n>  endive's functions per FuncGroup class (withMaxFunctionsPerClass)
   Prints {:compile-ms :compile-cpu-ms (process CPU, all threads, over the compile) :cpu-ms (process CPU from
   the compile start through run and flush) :run-ms :stdout :exit :fn {:hits :misses :puts} :jar <which compiler>}."
  (:import [java.io ByteArrayOutputStream]
           [java.nio.file Files Path]
           [run.endive.compiler Cache MachineFactoryCompiler MachineFactoryCompiler$Builder]
           [run.endive.runtime ByteArrayMemory HostFunction ImportValues Instance]
           [run.endive.wasm Parser]
           [run.endive.wasm.types MemoryLimits]
           [run.endive.wasi WasiExitException WasiOptions WasiPreview1]))

(set! *warn-on-reflection* true)

(defn- p ^Path [^String s] (Path/of s (into-array String [])))

(defn- peak-rss-mb
  "the process's peak resident set (VmHWM) in MB on Linux, else nil"
  []
  (try (some->> (String. (java.nio.file.Files/readAllBytes (p "/proc/self/status"))) (re-find #"VmHWM:\s+(\d+) kB") second parse-long (#(quot % 1024)))
       (catch Exception _ nil)))

(defn- cpu-ns ^long []
  (.getProcessCpuTime ^com.sun.management.OperatingSystemMXBean (java.lang.management.ManagementFactory/getOperatingSystemMXBean)))

(defn -main [& args]
  (let [[leg & more] args
        flags (set (filter #(= "--no-run" %) more))
        o (apply hash-map (remove flags more))
        blob (when-let [f (get o "--blob")] (Files/readAllBytes (p f)))
        saved (atom nil)
        module (Parser/parse (Files/readAllBytes (p leg)))
        cache (reify Cache (get [_ _] blob) (putIfAbsent [_ _ b] (reset! saved b)))
        fnc (when-let [d (get o "--fn")] ((requiring-resolve (quote vs.host.endive-fncache/dir-cache)) d))
        c0 (cpu-ns)
        t0 (System/nanoTime)
        ^MachineFactoryCompiler$Builder b (.withCache (MachineFactoryCompiler/builder module) cache)
        ^MachineFactoryCompiler$Builder b (if-let [n (get o "--per-class")] (.withMaxFunctionsPerClass b (int (parse-long n))) b)
        ^MachineFactoryCompiler$Builder b (if fnc (clojure.lang.Reflector/invokeInstanceMethod b "withFunctionCache" (object-array [(:cache fnc)])) b)
        factory (.compile b)
        compile-ms (/ (- (System/nanoTime) t0) 1e6)
        compile-cpu-ms (/ (- (cpu-ns) c0) 1e6)
        _ (when fnc ((requiring-resolve (quote vs.host.endive-fncache/compiled!)) fnc))
        _ (when-let [f (get o "--save-blob")] (when @saved (Files/write (p f) ^bytes @saved ^"[Ljava.nio.file.OpenOption;" (make-array java.nio.file.OpenOption 0))))
        out (ByteArrayOutputStream.)
        [run-ms exit] (if (flags "--no-run") [nil nil]
                          (let [wasi (-> (WasiPreview1/builder)
                                         (.withOptions (-> (WasiOptions/builder) (.withStdout out) (.withStderr out) (.build)))
                                         (.build))
                                isec (.importSection module)
                                wanted (set (for [i (range (.importCount isec)) :let [imp (.getImport isec (int i))]] [(.module imp) (.name imp)]))
                                iv (-> (ImportValues/builder)
                                       (.withFunctions (filterv (fn [^HostFunction h] (wanted [(.module h) (.name h)])) (.toHostFunctions wasi)))
                                       (.build))
                                t1 (System/nanoTime)
                                inst (-> (Instance/builder module) (.withImportValues iv)
                                         (.withMachineFactory ^java.util.function.Function factory)
                                         (.withMemoryFactory (reify java.util.function.Function (apply [_ l] (ByteArrayMemory. ^MemoryLimits l))))
                                         (.withStart false) (.build))
                                exit (try (when-let [f (.export ^Instance inst "_start")] (.apply f (long-array 0))) 0
                                          (catch WasiExitException e (.exitCode e)))]
                            [(/ (- (System/nanoTime) t1) 1e6) exit]))
        t2 (System/nanoTime)
        _ (when fnc ((requiring-resolve (quote vs.host.endive-fncache/flush!)) fnc))
        flush-ms (/ (- (System/nanoTime) t2) 1e6)
        cpu-ms (/ (- (cpu-ns) c0) 1e6)]
    (println (pr-str {:leg leg :compile-ms (Math/round (double compile-ms)) :compile-cpu-ms (Math/round (double compile-cpu-ms))
                      :cpu-ms (Math/round (double cpu-ms)) :run-ms (when run-ms (Math/round (double run-ms)))
                      :flush-ms (Math/round (double flush-ms)) :rss-peak-mb (peak-rss-mb) :exit exit :stdout (.toString out "UTF-8") :blob (some? blob)
                      :fn (when fnc @(:stats fnc))
                      :jar (-> (Class/forName "run.endive.compiler.MachineFactoryCompiler") .getProtectionDomain .getCodeSource .getLocation str)}))
    (shutdown-agents)
    (System/exit 0)))
