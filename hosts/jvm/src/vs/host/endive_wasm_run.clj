(ns vs.host.endive-wasm-run
  "Track A's runner: a VS leg through the wasm-emitting backend (vs.host.endive-wasm) and wasmtime IN THIS JVM (the
   C API through FFM, vs.host.wasmtime), with a content-addressed cache of what the cold path makes.

     clojure -M:endive-wasm-run <in.wasm> [-O | -O2] [--cache <dir> | --no-cache] [--receipt <r.edn>] [-- program args…]

   THE COLD PATH: endive parses the leg, the backend emits a module, wasmtime compiles it; the run instantiates it
   (WASI preview1: argv, stdio inherited) and calls `_start`.
   THE CACHE (ON BY DEFAULT: --cache <dir>, else default-cache; --no-cache turns it off — a run always pre-caches): the key is sha256 over the input's sha256, the backend's version, the pass level and
   wasmtime's version and engine flags (key-of). <dir>/<key>.wasm is the emitted module and <dir>/<key>.cwasm wasmtime's
   precompiled form (wasmtime_module_serialize). A hit deserializes the .cwasm and runs: no parse, no emit, no compile.
   Entries are written whole and then renamed into place. The directory must be private to the user: wasmtime trusts
   a .cwasm it deserializes (the same rule as `wasmtime run --allow-precompiled`).
   Exit: the program's exit status; 134 when it traps; 1 a host failure; 2 usage. The receipt (stderr, and --receipt)
   carries the phase times. -Dvs.endive.parse=whole makes a miss parse with endive's whole validated parse (emit) instead of
   emit-fast, for comparison."
  (:require [clojure.java.io :as io]
            [vs.host.endive-wasm :as ew]
            [vs.host.wasmtime :as w])
  (:import [java.lang.foreign MemorySegment ValueLayout]
           [java.nio.file Files Path StandardCopyOption]
           [java.security MessageDigest]
           [java.lang ProcessHandle]))

(set! *warn-on-reflection* true)

(def wasmtime-version "45.0.1")
(def engine-flags "threads=y,shared-memory=y,exceptions=y,max-wasm-stack=67108864")

(defn- ms-since ^double [^long t0] (/ (- (System/nanoTime) t0) 1e6))

(defn- emsg [err trap]
  (cond (and err (not (w/null? err))) (w/message w/wasmtime_error_message err)
        (and trap (not (w/null? trap))) (w/message w/wasm_trap_message trap)
        :else ""))

(defn compile-settings
  "wasmtime's compile settings from -Dvs.wasmtime.compile=k=v,… (strategy=cranelift|winch, opt=none|speed|size,
   regalloc=backtracking|single-pass, parallel=y|n, pooling=y|n, exceptions=y|n, cache=<wasmtime cache toml>; Winch does not take exceptions=y); unset keys keep wasmtime's defaults -> a sorted map"
  []
  (into (sorted-map)
        (for [kv (.split (System/getProperty "vs.wasmtime.compile" "") ",") :when (seq kv)
              :let [[k v] (.split ^String kv "=" 2)]]
          [k v])))

(defn engine-key
  "the engine part of the cache key: engine-flags, plus the compile settings when any are set (a default run's keys
   are unchanged)"
  []
  (let [s (compile-settings)]
    (if (empty? s) engine-flags (str engine-flags "," (clojure.string/join "," (for [[k v] s] (str k "=" v)))))))

(defn engine
  "a wasmtime engine configured as `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W
   max-wasm-stack=67108864` (wasmtime's own compile cache NOT loaded: compile times here are compiles), with the
   compile settings applied"
  []
  (let [cfg (w/wasm_config_new)
        pick (fn [k m] (when-let [v (get (compile-settings) k)]
                         (if (contains? m v) (get m v) (throw (ex-info (str "vs.wasmtime.compile: " k "=" v " (one of " (keys m) ")") {})))))]
    ;; wasmtime panics (aborting this JVM) when Winch meets exceptions=y: refuse it here instead
    (when (and (= "winch" (get (compile-settings) "strategy")) (not= "n" (get (compile-settings) "exceptions")))
      (throw (ex-info "vs.wasmtime.compile: strategy=winch needs exceptions=n (Winch has no exception handling)" {})))
    (w/wasmtime_config_wasm_threads_set cfg true)
    (w/wasmtime_config_shared_memory_set cfg true)
    (w/wasmtime_config_wasm_exceptions_set cfg (not= "n" (get (compile-settings) "exceptions")))
    (w/wasmtime_config_async_stack_size_set cfg (+ 67108864 2097152))
    (w/wasmtime_config_max_wasm_stack_set cfg 67108864)
    (when-let [v (pick "strategy" {"auto" 0 "cranelift" 1 "winch" 2})] (w/wasmtime_config_strategy_set cfg v))
    (when-let [v (pick "opt" {"none" 0 "speed" 1 "size" 2})] (w/wasmtime_config_cranelift_opt_level_set cfg v))
    (when-let [v (pick "regalloc" {"backtracking" 0 "single-pass" 1})] (w/wasmtime_config_cranelift_regalloc_algorithm_set cfg v))
    (when-let [v (pick "parallel" {"y" true "n" false})] (w/wasmtime_config_parallel_compilation_set cfg v))
    ;; wasmtime's own module cache (keyed by the EMITTED bytes, so it sits after parse and emit): cache=<toml file>
    (when-let [f (get (compile-settings) "cache")]
      (let [err (w/wasmtime_config_cache_config_load cfg (w/cstr f))]
        (when-not (w/null? err) (throw (ex-info (str "wasmtime cache config " f ": " (emsg err nil)) {})))))
    (when (pick "pooling" {"y" true "n" false})
      ;; one instance per run: a pool of one of each
      (let [p (w/wasmtime_pooling_allocation_config_new)]
        (w/wasmtime_pooling_allocation_config_total_memories_set p 4)
        (w/wasmtime_pooling_allocation_config_total_tables_set p 4)
        (w/wasmtime_pooling_allocation_config_total_stacks_set p 4)
        (w/wasmtime_pooling_allocation_config_total_core_instances_set p 4)
        (w/wasmtime_pooling_allocation_strategy_set cfg p)))
    (w/wasm_engine_new_with_config cfg)))

(defn compile!
  "module bytes -> a wasmtime_module_t*"
  [engine ^bytes bin]
  (let [mout (w/alloc 8)
        ^MemorySegment code (w/alloc (max 1 (alength bin)))
        _ (.copyFrom code (MemorySegment/ofArray bin))
        err (w/wasmtime_module_new engine code (long (alength bin)) mout)]
    (when-not (w/null? err) (throw (ex-info (str "wasmtime compile: " (emsg err nil)) {})))
    (w/deref-ptr mout)))

(defn serialize ^bytes [module]
  (let [^MemorySegment v (w/alloc 16)
        err (w/wasmtime_module_serialize module v)]
    (when-not (w/null? err) (throw (ex-info (str "wasmtime serialize: " (emsg err nil)) {})))
    (let [n (.get v ValueLayout/JAVA_LONG 0) ^MemorySegment d (.get v ValueLayout/ADDRESS 8)
          b (.toArray (.reinterpret d n) ValueLayout/JAVA_BYTE)]
      (w/wasm_byte_vec_delete v)
      b)))

(defn deserialize
  "precompiled bytes (from serialize, this engine's configuration) -> a wasmtime_module_t*"
  [engine ^bytes b]
  (let [mout (w/alloc 8)
        ^MemorySegment code (w/alloc (max 1 (alength b)))
        _ (.copyFrom code (MemorySegment/ofArray b))
        err (w/wasmtime_module_deserialize engine code (long (alength b)) mout)]
    (when-not (w/null? err) (throw (ex-info (str "wasmtime deserialize: " (emsg err nil)) {})))
    (w/deref-ptr mout)))

(defn run-module!
  "instantiate module (WASI: argv, stdin/stderr inherited, stdout inherited or to the file stdout-path) and call `_start`
   -> the exit status (134 a trap)"
  [engine module argv stdout-path]
  (let [store (w/wasmtime_store_new engine w/NULL w/NULL)
        cx (w/wasmtime_store_context store)
        wasi (w/wasi_config_new)]
    (try
      (w/wasi_config_set_argv wasi (long (count argv)) (w/cstrs argv))
      (w/wasi_config_inherit_stdin wasi)
      (w/wasi_config_inherit_stderr wasi)
      (if stdout-path
        (when-not (w/wasi_config_set_stdout_file wasi (w/cstr stdout-path)) (throw (ex-info (str "cannot open " stdout-path) {})))
        (w/wasi_config_inherit_stdout wasi))
      (let [err (w/wasmtime_context_set_wasi cx wasi)]
        (when-not (w/null? err) (throw (ex-info (str "WASI: " (emsg err nil)) {}))))
      (let [lk (w/wasmtime_linker_new engine)
            err (w/wasmtime_linker_define_wasi lk)
            _ (when-not (w/null? err) (throw (ex-info (str "defining WASI: " (emsg err nil)) {})))
            inst (w/alloc 16) trap (w/alloc 8)
            err (w/wasmtime_linker_instantiate lk cx module inst trap)
            _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap))))
                (throw (ex-info (str "instantiating: " (emsg err (w/deref-ptr trap))) {})))
            ex (w/alloc 32)
            _ (when-not (w/wasmtime_instance_export_get cx inst (w/cstr "_start") 6 ex)
                (throw (ex-info "no _start export" {})))
            trap (w/alloc 8)
            err (w/wasmtime_func_call cx (.asSlice ^MemorySegment ex 8 16) w/NULL 0 w/NULL 0 trap)
            status (w/alloc 4)]
        (cond (not (w/null? err))
              (if (w/wasmtime_error_exit_status err status) (.get ^MemorySegment status ValueLayout/JAVA_INT 0)
                  (do (binding [*out* *err*] (println "endive-wasm-run: trapped:" (emsg err nil))) 134))
              (not (w/null? (w/deref-ptr trap)))
              (do (binding [*out* *err*] (println "endive-wasm-run: trapped:" (emsg nil (w/deref-ptr trap)))) 134)
              :else 0))
      (finally (w/wasmtime_store_delete store)))))

(defn- hex [^bytes b] (apply str (map (fn [x] (format "%02x" (bit-and (int x) 255))) b)))
(defn sha256-hex ^String [^bytes b] (hex (.digest (MessageDigest/getInstance "SHA-256") b)))

(defn key-of
  "the cache key: sha256 of input sha256 · backend version · level · wasmtime version · engine flags"
  [in-sha level]
  (sha256-hex (.getBytes (str "endive-wasm/" ew/backend-version "/O" level "/wasmtime-" wasmtime-version "/" (engine-key) "/" in-sha) "UTF-8")))

(defn- write-atomic! [^String p ^bytes b]
  (let [tmp (Path/of (str p ".tmp-" (.pid (ProcessHandle/current)) "-" (System/nanoTime)) (into-array String []))]
    (Files/write tmp b ^"[Ljava.nio.file.OpenOption;" (into-array java.nio.file.OpenOption []))
    (Files/move tmp (Path/of p (into-array String [])) (into-array java.nio.file.CopyOption [StandardCopyOption/ATOMIC_MOVE StandardCopyOption/REPLACE_EXISTING]))))

(defn prepare!
  "in-bytes, level, cache dir (nil: none) -> {:module :cache :hit/:miss/nil :key :ms {phase ms} :emit {the emit receipt}}"
  [engine ^bytes in level cache]
  (let [t0 (System/nanoTime)
        in-sha (sha256-hex in)
        k (key-of in-sha level)
        cw (when cache (io/file cache (str k ".cwasm")))
        t-key (ms-since t0)]
    (if (and cw (.exists ^java.io.File cw))
      (let [t1 (System/nanoTime)
            b (Files/readAllBytes (.toPath ^java.io.File cw))
            t-read (ms-since t1)
            t2 (System/nanoTime)
            m (deserialize engine b)]
        {:module m :cache :hit :key k :ms {:key t-key :read t-read :deserialize (ms-since t2)}})
      (let [r (if (= "whole" (System/getProperty "vs.endive.parse")) (ew/emit in level) (ew/emit-fast in level))
            t3 (System/nanoTime)
            m (compile! engine (:bytes r))
            t-compile (ms-since t3)]
        (when cw
          (.mkdirs (io/file cache))
          (write-atomic! (str (io/file cache (str k ".wasm"))) (:bytes r))
          (write-atomic! (str cw) (serialize m)))
        {:module m :cache (when cache :miss) :key k :emit (dissoc r :bytes)
         :ms (merge {:key t-key} (:ms r) {:compile t-compile})}))))

(defn deserialize-file
  "a precompiled module file (serialize's bytes, this engine's configuration) -> a wasmtime_module_t*; wasmtime maps
   the file itself (wasmtime_module_deserialize_file), so the bytes are neither read into the JVM nor copied"
  [engine ^String path]
  (let [mout (w/alloc 8)
        err (w/wasmtime_module_deserialize_file engine (w/cstr path) mout)]
    (when-not (w/null? err) (throw (ex-info (str "wasmtime deserialize: " (emsg err nil)) {})))
    (w/deref-ptr mout)))

;; ── the input's digest, remembered by (path, size, mtime) ─────────────────────────────────────────────────────
;; A cached run needs only the key, and the key needs the input's sha256: 1.8 MB hashed by a cold JVM is ~50 ms
;; (SHA-256 runs interpreted until the JIT reaches it). <cache>/index/<h>.txt remembers, per input path, the size and
;; modification time (ns) the digest was taken at; a run whose input still has both reuses the digest without
;; reading the input. Any other run hashes and rewrites the entry.

(defn- index-file ^java.io.File [cache ^String abs]
  (io/file cache "index" (str (Integer/toHexString (.hashCode abs)) ".txt")))

(defn- stat [^Path p]
  [(Files/size p) (.to (Files/getLastModifiedTime p (into-array java.nio.file.LinkOption [])) java.util.concurrent.TimeUnit/NANOSECONDS)])

(defn indexed-sha
  "the input's sha256 from the index when its path, size and mtime match, else nil"
  [cache ^Path p]
  (when cache
    (let [abs (str (.toAbsolutePath p)) f (index-file cache abs)]
      (when (.exists f)
        (let [[a s m h] (.split (Files/readString (.toPath f)) "\n")
              [size mtime] (stat p)]
          (when (and (= a abs) (= s (str size)) (= m (str mtime)) h) h))))))

(defn- index! [cache ^Path p ^String sha]
  (let [abs (str (.toAbsolutePath p)) f (index-file cache abs) [size mtime] (stat p)]
    (.mkdirs (.getParentFile f))
    (write-atomic! (str f) (.getBytes (str abs "\n" size "\n" mtime "\n" sha "\n") "UTF-8"))))

(defn prepare-file!
  "like prepare!, from the input's path: a hit whose digest the index remembers reads nothing of the input and maps the
   .cwasm; the engine is a delay, forced only when a module is made"
  [engine-d ^String in level cache]
  (let [t0 (System/nanoTime)
        p (Path/of in (into-array String []))
        known (indexed-sha cache p)
        bytes (when-not known (Files/readAllBytes p))
        in-sha (or known (sha256-hex bytes))
        k (key-of in-sha level)
        cw (when cache (io/file cache (str k ".cwasm")))
        t-key (ms-since t0)]
    (when (and cache (not known)) (index! cache p in-sha))
    (if (and cw (.exists ^java.io.File cw))
      (let [t2 (System/nanoTime)
            e @engine-d
            t3 (System/nanoTime)
            m (deserialize-file e (str cw))]
        {:module m :cache :hit :key k :ms {:key t-key :index (boolean known) :engine-wait (/ (- t3 t2) 1e6) :deserialize (ms-since t3)}})
      (assoc (prepare! @engine-d (or bytes (Files/readAllBytes p)) level cache) :index (boolean known)))))

(defn default-cache
  "the cache a run uses unless told otherwise: $VS_ENDIVE_WASM_CACHE, else $XDG_CACHE_HOME/vs-endive-wasm, else
   ~/.cache/vs-endive-wasm — so every run pre-caches what it compiled"
  []
  (or (System/getenv "VS_ENDIVE_WASM_CACHE")
      (str (or (System/getenv "XDG_CACHE_HOME") (str (System/getProperty "user.home") "/.cache")) "/vs-endive-wasm")))

(defn -main [& args]
  (let [[mine prog] (split-with (fn [a] (not= a "--")) args)
        level (cond (some #{"-O2"} mine) 2 (some #{"-O"} mine) 1 :else 0)
        [in & more] (remove #{"-O" "-O2" "--no-cache"} mine)
        o (apply hash-map more)
        cache (cond (some #{"--no-cache"} mine) nil
                    (get o "--cache") (get o "--cache")
                    :else (default-cache))]
    (when (nil? in)
      (binding [*out* *err*] (println "usage: endive-wasm-run <in.wasm> [-O | -O2] [--cache <dir> | --no-cache] [--receipt <r.edn>] [-- args…]"))
      (System/exit 2))
    (let [t0 (System/nanoTime)
          ;; the engine (libwasmtime's load, the first downcalls: ~90 ms cold) is made on another thread while the
          ;; key is found
          ef (future (engine))
          p (prepare-file! ef in level cache)
          t1 (System/nanoTime)
          e @ef
          rc (run-module! e (:module p) (into [in] (rest prog)) nil)
          rcpt (assoc (dissoc p :module) :in in :level level :exit rc
                      :ms (assoc (:ms p) :prepare (/ (- t1 t0) 1e6) :run (ms-since t1)))]
      (flush)
      (binding [*out* *err*] (println (pr-str rcpt)))
      (when-let [f (get o "--receipt")] (spit f (str (pr-str rcpt) "\n")))
      (System/exit rc))))

(def ^:private train-module
  "a minimal WASI command: (func (export \"_start\"))"
  (byte-array (map unchecked-byte [0x00 0x61 0x73 0x6d 0x01 0x00 0x00 0x00
                                   0x01 0x04 0x01 0x60 0x00 0x00
                                   0x03 0x02 0x01 0x00
                                   0x07 0x0a 0x01 0x06 0x5f 0x73 0x74 0x61 0x72 0x74 0x00 0x00
                                   0x0a 0x04 0x01 0x02 0x00 0x0b])))

(defn aot-train
  "vs.host.boot's AOT training workload (run in the training JVM only): -main's path over a minimal module in a
   private temporary directory, a miss (parse, emit, compile, serialize, index) and then a hit (index, mapped
   deserialize, run), so the cache archives the classes and profiles a real run loads, not only the namespaces'"
  []
  (let [d (Files/createTempDirectory "vs-aot-train" (make-array java.nio.file.attribute.FileAttribute 0))
        in (str (.resolve d "t.wasm")) cache (str (.resolve d "cache"))]
    (try
      (Files/write (.resolve d "t.wasm") ^bytes train-module ^"[Ljava.nio.file.OpenOption;" (make-array java.nio.file.OpenOption 0))
      (let [ef (future (engine))]
        (dotimes [_ 2]
          (let [t0 (System/nanoTime) p (prepare-file! ef in 1 cache) t1 (System/nanoTime)
                rc (run-module! @ef (:module p) [in] nil)]
            (pr-str (assoc (dissoc p :module) :in in :level 1 :exit rc
                           :ms (assoc (:ms p) :prepare (/ (- t1 t0) 1e6) :run (ms-since t1)))))))
      (finally
        (doseq [^java.io.File f (reverse (file-seq (.toFile d)))] (.delete f))))))
