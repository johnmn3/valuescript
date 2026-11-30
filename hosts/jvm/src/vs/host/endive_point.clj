(ns vs.host.endive-point
  "W7-C — the JVM execution point of 'one jar, three execution points' (IMPL-PLAN §3.7 Runners, §5 W7-C), on
   teavm-driver's JVM runner (vs.host.endive-jit, claude/bazel-w7-jvm-runner): the same jar reader
   (jar-leg), grant shape (world ∩ policy), §3.7 JIT key (jit-action / action-key) and tier-2 JIT cache
   (open-store! / lookup / record!) — reused, not re-implemented — plus what the three-point gate needs and
   the W7-B runner does not do: it enforces the grant from the leg's CAPABILITY MAP ON FILE (written by VS,
   vs.toolchain.invs-runner/capmap-edn: build-proof's Layer-2 rows, so all three points decide from one
   table), binds endive's own WASI preview1 host functions for the granted imports only, and runs `_start`.

     clojure -M:endive-point <jar> --cache <dir> --capmap <leg.capmap.edn> [--leg s] [--policy a,b]
                             [--platform p] [--receipt out.edn]

   Refusals (exit 3, before anything is bound or compiled), one line on stderr `endive-point: REFUSED <cap> …`:
   the capability map is not this leg's (sha256 mismatch: no map on file), an import the map does not row,
   or an import whose capabilities leave the grant — named as the first such capability (sorted), with every
   extra capability and the imports reaching it, and the leg sha256 (John's shared-runtime ruling, 6279f59c).
   Exit 0 ran · 1 other failure · 2 usage · 3 refused. The guest's stdout is this process's stdout."
  (:require [clojure.edn :as edn]
            [clojure.string :as str]
            [vs.host.endive-jit :as ej])
  (:import [java.io ByteArrayOutputStream]
           [run.endive.compiler Cache MachineFactoryCompiler]
           [run.endive.runtime ByteArrayMemory HostFunction ImportValues Instance]
           [run.endive.wasm.types MemoryLimits]
           [run.endive.wasi WasiExitException WasiOptions WasiPreview1]
           [run.endive.wasm Parser WasmModule]))

(set! *warn-on-reflection* true)

(defn- refuse! [label leg md cap msg data]
  (throw (ex-info (str "instantiation refused: " label " leg " leg " (sha256 " md ") " msg)
                  (assoc data :code :outside-grant :capability cap))))

(defn admit
  "the JVM point's own grant check over the capability map -> {:grant [...] :imports [[module name caps]…]}"
  [l md capmap policy]
  (let [label (:label l) leg (:leg l)]
    (when (not= md (:leg-sha256 capmap))
      (refuse! label leg md "no-capability-map"
               (str "— no capability map on file for this leg (map is for " (:leg-sha256 capmap) ")") {}))
    (let [g (ej/grant-shape (:world l) policy)
          gs (set g)
          module (Parser/parse ^bytes (:module l))
          isec (.importSection module)
          imports (mapv (fn [i] (let [imp (.getImport isec (int i))] [(.module imp) (.name imp)]))
                        (range (.importCount isec)))
          rows (into {} (map (fn [[mo n cs]] [[mo n] cs]) (:imports capmap)))
          unmapped (first (remove (fn [k] (contains? rows k)) imports))]
      (when unmapped
        (refuse! label leg md (str/join "/" unmapped)
                 (str "— import " (str/join "/" unmapped) " has no row in the capability map") {}))
      (let [extras (reduce (fn [acc k] (reduce (fn [a c] (if (gs c) a (update a c (fnil conj []) (str/join "/" k))))
                                               acc (get rows k)))
                           (sorted-map) imports)]
        (when (seq extras)
          (let [cap (first (keys extras))]
            (refuse! label leg md cap (str "needs " cap " — not in META-INF/vs/caps.edn grant (extras "
                                           (pr-str extras) ")")
                     {:extras extras :grant g})))
        {:grant g :module module :imports imports}))))

(defn run-point
  [jar cache-root opts]
  (let [root (ej/open-store! cache-root)
        pf (or (:platform opts) "jvm-21")
        l (ej/jar-leg jar (:leg opts))
        ^bytes mb (:module l)
        md (ej/sha256-bytes mb)
        capmap (edn/read-string (slurp (:capmap opts)))
        {:keys [grant imports] :as ad} (admit l md capmap (:policy opts))
        ^run.endive.wasm.WasmModule module (:module ad)
        action (ej/jit-action md ej/runtime pf grant)
        k (ej/action-key action)
        state (atom {:cache nil :artifact nil})
        cache (reify Cache
                (get [_ _ekey]
                  (let [b (ej/lookup root k action)]
                    (swap! state assoc :cache (if b :hit :miss) :artifact b)
                    b))
                (putIfAbsent [_ _ekey b]
                  (swap! state assoc :artifact b)
                  (ej/record! root action b)))
        factory (-> (MachineFactoryCompiler/builder module) (.withCache cache) (.compile))
        out (ByteArrayOutputStream.)
        err (ByteArrayOutputStream.)
        wasi (-> (WasiPreview1/builder)
                 (.withOptions (-> (WasiOptions/builder) (.withStdout out) (.withStderr err) (.build)))
                 (.build))
        wanted (set imports)
        host-fns (filterv (fn [^HostFunction h] (wanted [(.module h) (.name h)])) (.toHostFunctions wasi))
        iv (-> (ImportValues/builder) (.withFunctions host-fns) (.build))
        inst (-> (Instance/builder module) (.withImportValues iv)
                 (.withMachineFactory ^java.util.function.Function factory)
                 (.withMemoryFactory (reify java.util.function.Function (apply [_ l] (ByteArrayMemory. ^MemoryLimits l))))
                 (.withStart false) (.build))]
    ;; a compiled VS leg ends in proc_exit: endive raises it as WasiExitException(code) — the guest's exit, not a failure
    (let [exit (try (when-let [f (.export ^Instance inst "_start")] (.apply f (long-array 0))) 0
                    (catch WasiExitException e (.exitCode e)))
          stdout (.toString out "UTF-8")
          ^bytes art (:artifact @state)]
      {:label (:label l) :leg (:leg l) :key k :module-digest md :grant grant
       :bound (vec (sort (map (fn [^HostFunction h] (str (.module h) "/" (.name h))) host-fns)))
       :cache (:cache @state) :artifact-size (when art (alength art))
       :machine (.getName (class (.getMachine ^Instance inst)))
       :stdout stdout :stderr (.toString err "UTF-8") :exit exit})))

(defn- usage []
  (binding [*out* *err*]
    (println "usage: endive-point <jar> --cache <dir> --capmap <f> [--leg s] [--policy a,b] [--platform p] [--receipt f]"))
  (System/exit 2))

(defn -main [& args]
  (let [[jar & more] args
        opts (loop [[a b & r] more m {}]
               (cond (nil? a) m
                     (nil? b) (usage)
                     (= a "--cache") (recur r (assoc m :cache b))
                     (= a "--capmap") (recur r (assoc m :capmap b))
                     (= a "--leg") (recur r (assoc m :leg (keyword b)))
                     (= a "--policy") (recur r (assoc m :policy (set (remove str/blank? (str/split b #",")))))
                     (= a "--platform") (recur r (assoc m :platform b))
                     (= a "--receipt") (recur r (assoc m :receipt b))
                     :else (usage)))]
    (when (or (nil? jar) (nil? (:cache opts)) (nil? (:capmap opts))) (usage))
    (let [code (try
                 (let [r (run-point jar (:cache opts) opts)]
                   (print (:stdout r)) (flush)
                   (when (:receipt opts) (spit (:receipt opts) (str (pr-str r) "\n")))
                   (binding [*out* *err*] (println (str "endive-point: " (name (:cache r)) " " (:key r))))
                   (:exit r))
                 (catch clojure.lang.ExceptionInfo e
                   (let [d (ex-data e)]
                     (binding [*out* *err*]
                       (println (str "endive-point: " (if (= :outside-grant (:code d)) (str "REFUSED " (:capability d) " ") "")
                                     (ex-message e))))
                     (if (= :outside-grant (:code d)) 3 1))))]
      (shutdown-agents)
      (System/exit code))))
