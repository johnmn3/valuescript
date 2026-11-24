(ns vs.host.jvm
    "The JVM host: runs a VS module the way `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W
   max-wasm-stack=67108864` does — WASI preview1 with the arguments, `--env`, `--dir HOST::GUEST` preopens and the three
   stdio streams — on wasmtime's C API through Java's FFM (vs.host.wasmtime). Its reference is vs/hosts/eve-mmap's
   vs-eve-host.c, whose main this follows step for step. It decides nothing a program means.

     clojure -M:run [--dir HOST::GUEST]… [--env NAME=VALUE]… [--template <builder.wasm>] <program.wasm> [args…]

   THE SESSION POSTURE — a program that imports its memory (`env.memory`: THE SESSION's builder copy,
   vs/toolchain/session-copy.vs). The host makes that shared memory, serves the program's fd 1 and fd 0 through the stdio
   shim (stdio_shim.wat: every other descriptor stays WASI's) and serves ONE vs.host op on them: the frame
   [<rid>,\"session\",\"delta\",<stream>,<base>,<first>] runs THE LINK's delta flavor as a one-shot child — the builder
   named by --template (its directory preopened after the program's) with `pairlink <builder> program delta <base>
   <first> <stream>` over the program's first preopen — then installs the delta it wrote (<stream stem>.wasm) against
   the running instance: the funcref table `tbl` grown to the delta's table import, every import `c.<name>` the
   instance's export `<name>`, its `run` called; the answer {\"t\":\"ans\",\"r\":<rid>,\"v\":[<run's i32>,<the table's
   size>]} (or \"error\") on fd 0. Every byte that is not a frame passes to stdout.

   Exit: the program's WASI exit code; 134 when it traps (the trap's message on stderr); 2 usage; 1 a host failure
   before the program ran."
    (:require [clojure.java.io]
              [clojure.string :as str]
              [vs.host.wasmtime :as w])
    (:import [java.lang.foreign MemorySegment ValueLayout]
             [java.io FileDescriptor FileOutputStream]
             [java.nio.file Files Path]))

(set! *warn-on-reflection* true)

(defn- die [code & msg] (binding [*out* *err*] (println (apply str "vs-jvm-host: " msg))) (System/exit code))

(defn- emsg [err trap]
       (cond (and err (not (w/null? err))) (w/message w/wasmtime_error_message err)
             (and trap (not (w/null? trap))) (w/message w/wasm_trap_message trap)
             :else ""))

(defn- fail [what err trap] (die 1 what ": " (emsg err trap)))

(defn- parse-args [args]
       (loop [[a b & more :as xs] args dirs [] envs [] tmpl nil]
             (cond
              (= a "--") {:dirs dirs :envs envs :template tmpl :rest (vec (rest xs))}
              (= a "--dir") (if b (recur more (conj dirs b) envs tmpl) (die 2 "usage: --dir HOST::GUEST"))
              (= a "--env") (if b (recur more dirs (conj envs b) tmpl) (die 2 "usage: --env NAME=VALUE"))
              (= a "--template") (if b (recur more dirs envs b) (die 2 "usage: --template <builder.wasm>"))
              (and a (str/starts-with? a "--")) (die 2 "unknown option " a)
              :else {:dirs dirs :envs envs :template tmpl :rest (vec xs)})))

(defn- split-dir [^String d]
       (let [i (.indexOf d "::")] (if (neg? i) [d d] [(subs d 0 i) (subs d (+ i 2))])))

(defn- read-bytes ^bytes [^String p] (Files/readAllBytes (Path/of p (into-array String []))))

(defn- compile-module
       "bytes -> [the module, nil] or [nil, the error's message]"
       [engine ^bytes bin]
       (let [mout (w/alloc 8)
             ^MemorySegment code (w/alloc (max 1 (alength bin)))
             _ (.copyFrom code (MemorySegment/ofArray bin))
             err (w/wasmtime_module_new engine code (long (alength bin)) mout)]
            (if (w/null? err) [(w/deref-ptr mout) nil] [nil (emsg err nil)])))

(defn- wasi-config
       "a WASI configuration: argv, env, stdio inherited, the preopens"
       [argv envs dirs]
       (let [wasi (w/wasi_config_new)]
            (w/wasi_config_set_argv wasi (long (count argv)) (w/cstrs argv))
            (let [kv (map (fn [^String e] (let [i (.indexOf e "=")]
                                               (when (neg? i) (die 2 "--env " e ": NAME=VALUE expected"))
                                               [(subs e 0 i) (subs e (inc i))])) envs)]
                 (w/wasi_config_set_env wasi (long (count kv)) (w/cstrs (map first kv)) (w/cstrs (map second kv))))
            (w/wasi_config_inherit_stdin wasi)
            (w/wasi_config_inherit_stdout wasi)
            (w/wasi_config_inherit_stderr wasi)
            (doseq [d dirs]
                   (let [[host guest] (split-dir d)]
                        (when-not (w/wasi_config_preopen_dir wasi (w/cstr host) (w/cstr guest) 3 3)
                                  (die 1 "--dir " d ": cannot preopen"))))
            wasi))

(defn- call-start
       "calls an instance's `_start` -> the exit status (134 a trap, its message on stderr)"
       [cx inst]
       (let [ex (w/alloc 32)]
            (when-not (and (w/wasmtime_instance_export_get cx inst (w/cstr "_start") 6 ex)
                           (= w/extern-func (.get ^MemorySegment ex ValueLayout/JAVA_BYTE 0)))
                      (die 1 "the program exports no _start"))
            (let [fn* (.asSlice ^MemorySegment ex 8 16)
                  trap (w/alloc 8)
                  err (w/wasmtime_func_call cx fn* w/NULL 0 w/NULL 0 trap)
                  status (w/alloc 4)]
                 (cond
                  (not (w/null? err))
                  (if (w/wasmtime_error_exit_status err status)
                      (.get ^MemorySegment status ValueLayout/JAVA_INT 0)
                      (do (binding [*out* *err*] (println "vs-jvm-host: the program trapped:" (emsg err nil))) 134))
                  (not (w/null? (w/deref-ptr trap)))
                  (do (binding [*out* *err*] (println "vs-jvm-host: the program trapped:" (emsg nil (w/deref-ptr trap)))) 134)
                  :else 0))))

;; ── the session posture ──────────────────────────────────────────────────────────────────────────────────────────

(def ^:private ^FileOutputStream stdout (FileOutputStream. FileDescriptor/out))
(def ^:private PREFIX "\u001b_vshost ")
(def ^:private TERM "\u001b\\")

(defn- latin1 ^String [^bytes b] (String. b "ISO-8859-1"))
(defn- bytes-of ^bytes [^String s] (.getBytes s "ISO-8859-1"))

(defn- run-delta
       "the frame's op: THE LINK's delta flavor as a one-shot child, then the delta installed and run -> the answer's json"
       [{:keys [engine dirs envs template]} cx sess-inst rid [stream base fst]]
       (let [[host-dir] (split-dir (first dirs))
             tfile (str (.getFileName (Path/of ^String template (into-array String []))))
             tdir (str (.getParent (.toAbsolutePath (Path/of ^String template (into-array String [])))))
             [tmod terr] (compile-module engine (read-bytes template))
             _ (when terr (throw (ex-info (str "the template: " terr) {})))
             store (w/wasmtime_store_new engine w/NULL w/NULL)
             ccx (w/wasmtime_store_context store)
             wasi (wasi-config [template "pairlink" tfile "program" "delta" (str base) (str fst) stream] envs
                               [(first dirs) (str tdir "::/t")])
             err (w/wasmtime_context_set_wasi ccx wasi)
             _ (when-not (w/null? err) (throw (ex-info (str "the child's WASI: " (emsg err nil)) {})))
             lk (w/wasmtime_linker_new engine)
             _ (w/wasmtime_linker_define_wasi lk)
             inst (w/alloc 16)
             trap (w/alloc 8)
             err (w/wasmtime_linker_instantiate lk ccx tmod inst trap)
             _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap))))
                     (throw (ex-info (str "the child: " (emsg err (w/deref-ptr trap))) {})))
             rc (call-start ccx inst)
             _ (w/wasmtime_store_delete store)
             _ (when (not= rc 0) (throw (ex-info (str "the delta link exited " rc) {})))
             stem (let [i (.lastIndexOf ^String stream ".")] (if (neg? i) stream (subs stream 0 i)))
             [dmod derr] (compile-module engine (read-bytes (str host-dir "/" stem ".wasm")))
             _ (when derr (throw (ex-info (str "the delta: " derr) {})))
             imps (w/imports dmod)
             ext (fn [nm] (let [e (w/alloc 32)]
                               (when-not (w/wasmtime_instance_export_get cx sess-inst (w/cstr nm) (long (count (.getBytes ^String nm "UTF-8"))) e)
                                         (throw (ex-info (str "the session exports no " nm) {})))
                               e))
             tbl (ext "tbl")
             ^MemorySegment tbl* (.asSlice ^MemorySegment tbl 8 24)
             _ (doseq [{:keys [kind type]} imps]
                      (when (= kind w/kind-table)
                            (let [lim (.reinterpret ^MemorySegment (w/wasm_tabletype_limits (w/wasm_externtype_as_tabletype_const type)) 8)
                                  mn (Integer/toUnsignedLong (.get lim ValueLayout/JAVA_INT 0))
                                  sz (w/wasmtime_table_size cx tbl*)]
                                 (when (> mn sz)
                                       (let [^MemorySegment init (w/alloc 32) prev (w/alloc 8)]
                                            (.fill init (byte 0))
                                            (.set init ValueLayout/JAVA_BYTE 0 (byte 5))   ; WASMTIME_FUNCREF, null
                                            (let [err (w/wasmtime_table_grow cx tbl* (long (- mn sz)) init prev)]
                                                 (when-not (w/null? err) (throw (ex-info (str "growing the table: " (emsg err nil)) {})))))))))
             ^MemorySegment xs (w/alloc (* 32 (max 1 (count imps))))
             _ (doseq [[i {:keys [name]}] (map-indexed vector imps)]
                      (MemorySegment/copy ^MemorySegment (ext name) 0 xs (long (* 32 i)) 32))
             dinst (w/alloc 16)
             trap (w/alloc 8)
             err (w/wasmtime_instance_new cx dmod xs (long (count imps)) dinst trap)
             _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap))))
                     (throw (ex-info (str "instantiating the delta: " (emsg err (w/deref-ptr trap))) {})))
             rx (w/alloc 32)
             _ (when-not (w/wasmtime_instance_export_get cx dinst (w/cstr "run") 3 rx)
                         (throw (ex-info "the delta exports no run" {})))
             ^MemorySegment res (w/alloc 32)
             trap (w/alloc 8)
             err (w/wasmtime_func_call cx (.asSlice ^MemorySegment rx 8 16) w/NULL 0 res 1 trap)
             _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap))))
                     (throw (ex-info (str "run: " (emsg err (w/deref-ptr trap))) {})))
             v (Integer/toUnsignedLong (.get res ValueLayout/JAVA_INT 8))]
            (str "{\"t\":\"ans\",\"r\":" rid ",\"v\":[" v "," (w/wasmtime_table_size cx tbl*) "]}\n")))

(defn- frame-op
       "one frame's json [rid family verb arg …] -> the answer line"
       [env cx sess-inst ^String json]
       (let [parts (mapv (fn [^String s] (let [t (str/trim s)] (if (str/starts-with? t "\"") (subs t 1 (dec (count t))) t)))
                         (str/split (subs json 1 (dec (count json))) #","))
             [rid family verb & args] parts]
            (try
             (if (and (= family "session") (= verb "delta"))
                 (run-delta env cx sess-inst rid args)
                 (str "{\"t\":\"ans\",\"r\":" rid ",\"error\":\"no host serves op " family "/" verb "\"}\n"))
             (catch Exception e
                    (str "{\"t\":\"ans\",\"r\":" rid ",\"error\":\"" (str/replace (str (ex-message e)) #"[\"\\\n]" " ") "\"}\n")))))

(defn- run-session
       "the session posture (the ns doc): the host-made memory, the shim, the frames"
       [{:keys [engine dirs envs rest] :as env} module mem-type]
       (let [store (w/wasmtime_store_new engine w/NULL w/NULL)
             cx (w/wasmtime_store_context store)
             err (w/wasmtime_context_set_wasi cx (wasi-config rest envs dirs))
             _ (when-not (w/null? err) (fail "configuring WASI" err nil))
             lk (w/wasmtime_linker_new engine)
             _ (w/wasmtime_linker_allow_shadowing lk true)
             err (w/wasmtime_linker_define_wasi lk)
             _ (when-not (w/null? err) (fail "defining WASI" err nil))
             smo (w/alloc 8)
             err (w/wasmtime_sharedmemory_new engine mem-type smo)
             _ (when-not (w/null? err) (fail "the shared memory" err nil))
             sm (w/deref-ptr smo)
             ^MemorySegment mem (.reinterpret ^MemorySegment (w/wasmtime_sharedmemory_data sm) 2147483648)
             ^MemorySegment mext (w/alloc 32)
             _ (do (.fill mext (byte 0)) (.set mext ValueLayout/JAVA_BYTE 0 (byte w/extern-sharedmemory))
                   (.set mext ValueLayout/ADDRESS 8 ^MemorySegment sm))
             err (w/wasmtime_linker_define lk cx (w/cstr "env") 3 (w/cstr "memory") 6 mext)
             _ (when-not (w/null? err) (fail "defining env.memory" err nil))
             sess (atom nil)   ; the session instance, once made
             acc (StringBuilder.)   ; fd 1's bytes not yet passed or cut
             answers (java.util.ArrayDeque.)   ; fd 0's bytes the bridge answered, ahead of stdin
             iov (fn [iovs n] (for [k (range n)]
                                   [(Integer/toUnsignedLong (.get mem ValueLayout/JAVA_INT_UNALIGNED (long (+ iovs (* 8 k)))))
                                    (Integer/toUnsignedLong (.get mem ValueLayout/JAVA_INT_UNALIGNED (long (+ iovs (* 8 k) 4))))]))
             pump (fn pump [caller]
                      (loop []
                            (let [s (str acc) i (.indexOf s "\u001b")]
                                 (cond
                                  (neg? i) (do (.write stdout (bytes-of s)) (.setLength acc 0))
                                  :else
                                  (do (when (pos? i) (.write stdout (bytes-of (subs s 0 i))) (.delete acc 0 i))
                                      (let [s (str acc)]
                                           (cond
                                            (and (< (count s) (count PREFIX)) (str/starts-with? PREFIX s)) nil   ; wait for more
                                            (not (str/starts-with? s PREFIX)) (do (.write stdout (bytes-of (subs s 0 1))) (.delete acc 0 1) (recur))
                                            :else
                                            (let [e (.indexOf s ^String TERM (count PREFIX))]
                                                 (when-not (neg? e)
                                                           (let [json (subs s (count PREFIX) e)]
                                                                (.delete acc 0 (+ e (count TERM)))
                                                                (.flush stdout)
                                                                (let [ans (frame-op env (w/wasmtime_caller_context caller) @sess json)]
                                                                     (doseq [b (bytes-of ans)] (.addLast answers b)))
                                                                (recur))))))))))
                      (.flush stdout))
             out-fn (fn [_env* caller args _nargs results _nresults]
                        (let [^MemorySegment a (.reinterpret ^MemorySegment args (* 32 4))
                              iovs (Integer/toUnsignedLong (.get a ValueLayout/JAVA_INT 40))
                              n (Integer/toUnsignedLong (.get a ValueLayout/JAVA_INT 72))
                              nw (Integer/toUnsignedLong (.get a ValueLayout/JAVA_INT 104))
                              tot (reduce (fn [t [p l]]
                                              (.append acc (latin1 (.toArray (.asSlice mem (long p) (long l)) ValueLayout/JAVA_BYTE)))
                                              (+ t l)) 0 (iov iovs n))]
                             (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nw) (int tot))
                             (pump caller)
                             (let [^MemorySegment r (.reinterpret ^MemorySegment results 32)]
                                  (.set r ValueLayout/JAVA_BYTE 0 (byte 0)) (.set r ValueLayout/JAVA_INT 8 (int 0)))
                             w/NULL))
             in-fn (fn [_env* _caller args _nargs results _nresults]
                       (let [^MemorySegment a (.reinterpret ^MemorySegment args (* 32 4))
                             iovs (Integer/toUnsignedLong (.get a ValueLayout/JAVA_INT 40))
                             n (Integer/toUnsignedLong (.get a ValueLayout/JAVA_INT 72))
                             nr (Integer/toUnsignedLong (.get a ValueLayout/JAVA_INT 104))
                             [p l] (first (iov iovs n))
                             got (if (or (nil? p) (zero? l))
                                     0
                                     (if (pos? (.size answers))
                                         (loop [k 0] (if (and (< k l) (pos? (.size answers)))
                                                         (do (.set mem ValueLayout/JAVA_BYTE (long (+ p k)) (byte (.removeFirst answers))) (recur (inc k)))
                                                         k))
                                         (let [buf (byte-array l) r (.read System/in buf 0 (int l))]
                                              (if (pos? r) (do (MemorySegment/copy (MemorySegment/ofArray buf) 0 mem (long p) (long r)) r) 0))))]
                            (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nr) (int got))
                            (let [^MemorySegment r (.reinterpret ^MemorySegment results 32)]
                                 (.set r ValueLayout/JAVA_BYTE 0 (byte 0)) (.set r ValueLayout/JAVA_INT 8 (int 0)))
                            w/NULL))
             _ (doseq [[nm f] [["out" out-fn] ["in" in-fn]]]
                      (let [err (w/wasmtime_linker_define_func lk (w/cstr "vshost") 6 (w/cstr nm) (long (count nm)) (w/functype-i32 4)
                                                               (w/upcall f) w/NULL w/NULL)]
                           (when-not (w/null? err) (fail (str "defining vshost." nm) err nil))))
        ;; the shim: fd_write / fd_read through it, every other descriptor WASI's
             wat (slurp (clojure.java.io/resource "vs/host/stdio_shim.wat"))
             ^MemorySegment wb (w/alloc 16)
             err (w/wasmtime_wat2wasm (w/cstr wat) (long (count (.getBytes ^String wat "UTF-8"))) wb)
             _ (when-not (w/null? err) (fail "the stdio shim" err nil))
             [shim serr] (compile-module engine (.toArray (.reinterpret ^MemorySegment (.get wb ValueLayout/ADDRESS 8) (.get wb ValueLayout/JAVA_LONG 0)) ValueLayout/JAVA_BYTE))
             _ (when serr (die 1 "the stdio shim: " serr))
             si (w/alloc 16)
             trap (w/alloc 8)
             err (w/wasmtime_linker_instantiate lk cx shim si trap)
             _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap)))) (fail "instantiating the shim" err (w/deref-ptr trap)))
             _ (doseq [nm ["fd_write" "fd_read"]]
                      (let [e (w/alloc 32)]
                           (w/wasmtime_instance_export_get cx si (w/cstr nm) (long (count nm)) e)
                           (let [err (w/wasmtime_linker_define lk cx (w/cstr "wasi_snapshot_preview1") 22 (w/cstr nm) (long (count nm)) e)]
                                (when-not (w/null? err) (fail (str "shadowing " nm) err nil)))))
             inst (w/alloc 16)
             trap (w/alloc 8)
             err (w/wasmtime_linker_instantiate lk cx module inst trap)
             _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap)))) (fail "instantiating the program" err (w/deref-ptr trap)))]
            (reset! sess inst)
            (let [rc (call-start cx inst)]
                 (pump nil)
                 rc)))

(defn run
      "runs the program; -> its exit status"
      [args]
      (let [{:keys [dirs envs rest template]} (parse-args args)
            _ (when (empty? rest) (die 2 "usage: vs-jvm-host [--dir HOST::GUEST]… [--env NAME=VALUE]… [--template <builder.wasm>] <program.wasm> [args…]"))
            program (first rest)
            cfg (w/wasm_config_new)]
           (w/wasmtime_config_wasm_threads_set cfg true)
           (w/wasmtime_config_shared_memory_set cfg true)
           (w/wasmtime_config_wasm_exceptions_set cfg true)
           (w/wasmtime_config_async_stack_size_set cfg (+ 67108864 2097152))   ; the engine refuses a wasm stack past it
           (w/wasmtime_config_max_wasm_stack_set cfg 67108864)
    ;; wasmtime's compile cache, as `wasmtime run` keeps it (its default configuration and directory)
           (let [err (w/wasmtime_config_cache_config_load cfg w/NULL)] (when-not (w/null? err) (fail "the compile cache" err nil)))
           (let [engine (w/wasm_engine_new_with_config cfg)
                 [module merr] (compile-module engine (read-bytes program))
                 _ (when merr (die 1 "compiling the program: " merr))
                 mem (first (filter (fn [{:keys [module name kind]}] (and (= module "env") (= name "memory") (= kind w/kind-memory)))
                                    (w/imports module)))]
                (if mem
                    (run-session {:engine engine :dirs dirs :envs envs :template template :rest rest} module
                                 (w/wasm_externtype_as_memorytype_const (:type mem)))
                    (let [store (w/wasmtime_store_new engine w/NULL w/NULL)
                          cx (w/wasmtime_store_context store)
                          err (w/wasmtime_context_set_wasi cx (wasi-config rest envs dirs))
                          _ (when-not (w/null? err) (fail "configuring WASI" err nil))
                          linker (w/wasmtime_linker_new engine)
                          err (w/wasmtime_linker_define_wasi linker)
                          _ (when-not (w/null? err) (fail "defining WASI" err nil))
                          inst (w/alloc 16)
                          trap (w/alloc 8)
                          err (w/wasmtime_linker_instantiate linker cx module inst trap)
                          _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap))))
                                  (fail "instantiating the program" err (w/deref-ptr trap)))]
                         (call-start cx inst))))))

(defn -main [& args]
      (let [status (run args)]
           (flush)
           (System/exit status)))
