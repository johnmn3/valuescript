(ns vs.host.endive-bench
  "JIT-vs-interpreter bench on endive (IMPL-PLAN §5 W7-B, evidence rule: reach and performance stated separately).
   One JVM process, single-threaded posture (the :endive-bench alias pins -XX:ActiveProcessorCount=1 and SerialGC),
   one mode per process:

     clojure -M:endive-bench <program.wasm> --mode jit|interp --reps N [--out receipt.edn]

   Rep 0 is COLD: parse + (jit: endive's MachineFactoryCompiler compile) + instantiate + run _start, in a JVM that
   has not run the module before. Reps 1..N-1 are WARM: instantiate from the already-parsed module (and, for jit,
   the already-compiled machine factory) + run _start. Every rep's stdout must equal rep 0's (REACH: the program
   ran to its exit with the expected output). Times are System/nanoTime wall-clock, milliseconds."
  (:require [clojure.string :as str])
  (:import [java.io ByteArrayOutputStream]
           [java.nio.file Files Path]
           [run.endive.compiler MachineFactoryCompiler]
           [run.endive.runtime ByteArrayMemory ImportValues Instance]
           [run.endive.wasm.types MemoryLimits]
           [run.endive.wasi WasiExitException WasiOptions WasiPreview1]
           [run.endive.wasm Parser WasmModule]))

(set! *warn-on-reflection* true)

(def ^:dynamic *memory*
  "the guest memory: \"bytebuffer\" (endive's default, ByteBufferMemory) or \"bytearray\" (ByteArrayMemory)"
  "bytebuffer")

(defn memory-factory
  "a Function<MemoryLimits, Memory> for kind, or nil for endive's default"
  [kind]
  (when (= kind "bytearray")
    (reify java.util.function.Function
      (apply [_ limits] (ByteArrayMemory. ^MemoryLimits limits)))))

(defn- run-once
  "instantiate module (machine factory mf or nil = interpreter) and run _start; [stdout exit-code]"
  [^WasmModule module mf]
  (let [out (ByteArrayOutputStream.)
        opts (-> (WasiOptions/builder) (.withStdout out) (.withArguments ["fib"]) (.build))
        wasi (-> (WasiPreview1/builder) (.withOptions opts) (.build))
        iv (-> (ImportValues/builder) (.addFunction (.toHostFunctions wasi)) (.build))
        b (-> (Instance/builder module) (.withImportValues iv))
        b (if mf (.withMachineFactory b mf) b)
        b (if-let [f (memory-factory *memory*)] (.withMemoryFactory b f) b)
        code (try (.build b) 0
                  (catch WasiExitException e (.exitCode e)))]
    (.close wasi)
    [(.toString out "UTF-8") code]))

(defn- ms [t0] (/ (double (- (System/nanoTime) t0)) 1e6))

(defn bench [^String path mode reps]
  (let [bytes (Files/readAllBytes (Path/of path (into-array String [])))
        t0 (System/nanoTime)
        module (Parser/parse bytes)
        parse-ms (ms t0)
        t1 (System/nanoTime)
        mf (when (= mode "jit") (MachineFactoryCompiler/compile module))
        compile-ms (ms t1)
        runs (vec (for [i (range reps)]
                    (let [t (System/nanoTime) [o c] (run-once module mf)] {:ms (ms t) :out o :exit c})))
        first-out (:out (first runs))]
    {:mode mode :wasm path :wasm-bytes (alength bytes) :reps reps
     :parse-ms parse-ms :compile-ms compile-ms
     :cold-ms (+ parse-ms compile-ms (:ms (first runs)))
     :run-ms (mapv :ms runs)
     :exit (mapv :exit runs)
     :output first-out
     :reach (every? (fn [r] (and (= first-out (:out r)) (= 0 (:exit r)))) runs)
     :jvm (str (System/getProperty "java.vm.name") " " (System/getProperty "java.version"))
     :cpus (.availableProcessors (Runtime/getRuntime)) :memory *memory*}))

(defn- stats [xs]
  (let [v (vec (sort xs)) n (count v)]
    {:n n :min (first v) :median (if (odd? n) (v (quot n 2)) (/ (+ (v (dec (quot n 2))) (v (quot n 2))) 2.0)) :max (peek v)}))

(defn summary
  "cold (rep 0 incl. parse + compile, one per process) and warm (reps 1.., all processes) stats per mode"
  [files]
  (let [rs (map (fn [f] (read-string (slurp f))) files)
        by (group-by :mode rs)]
    (into (sorted-map)
          (map (fn [[mode xs]]
                 [mode {:processes (count xs) :reach (every? :reach xs) :output (distinct (map :output xs))
                        :cold-ms (stats (map :cold-ms xs)) :compile-ms (stats (map :compile-ms xs))
                        :first-run-ms (stats (map (comp first :run-ms) xs))
                        :warm-run-ms (stats (mapcat (comp rest :run-ms) xs))}])
               by))))

(defn -main [& args]
  (when (= "summary" (first args))
    (let [s (summary (rest args))] (prn s) (shutdown-agents) (System/exit 0)))
  (let [[path & more] args
        o (apply hash-map more)
        r (binding [*memory* (get o "--memory" "bytebuffer")] (bench path (get o "--mode" "jit") (parse-long (get o "--reps" "5"))))]
    (println (pr-str (dissoc r :output)))
    (when-let [f (get o "--out")] (spit f (str (pr-str r) "\n")))
    (shutdown-agents)
    (System/exit (if (:reach r) 0 1))))
