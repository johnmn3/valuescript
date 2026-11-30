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
       (loop [[a b & more :as xs] args dirs [] envs [] tmpl nil serve #{}]
             (cond
              (= a "--") {:dirs dirs :envs envs :template tmpl :serve serve :rest (vec (rest xs))}
              (= a "--dir") (if b (recur more (conj dirs b) envs tmpl serve) (die 2 "usage: --dir HOST::GUEST"))
              (= a "--env") (if b (recur more dirs (conj envs b) tmpl serve) (die 2 "usage: --env NAME=VALUE"))
              (= a "--template") (if b (recur more dirs envs b serve) (die 2 "usage: --template <builder.wasm>"))
              (= a "--serve") (if (= b "endive") (recur more dirs envs tmpl (conj serve b)) (die 2 "usage: --serve endive"))
              (and a (str/starts-with? a "--")) (die 2 "unknown option " a)
              :else {:dirs dirs :envs envs :template tmpl :serve serve :rest (vec xs)})))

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

;; ── the plain posture's bridge (--serve FAMILY) ──────────────────────────────────────────────────────────────────

(defn- json-str
       "s as a JSON string literal"
       ^String [^String s]
       (let [sb (StringBuilder. "\"")]
            (doseq [^Character c s]
                   (let [ch (int (.charValue c))]
                        (cond (= ch 34) (.append sb "\\\"")
                              (= ch 92) (.append sb "\\\\")
                              (= ch 10) (.append sb "\\n")
                              (< ch 32) (.append sb (format "\\u%04x" ch))
                              :else (.append sb c))))
            (str (.append sb "\""))))

(defn- host-path
       "a guest path -> the host path its preopen maps it to (the longest guest prefix among --dir HOST::GUEST)"
       [dirs ^String p]
       (let [m (->> dirs (map split-dir)
                    (filter (fn [[_ g]] (or (= g "/") (= p g) (str/starts-with? p (str g "/")))))
                    (sort-by (fn [[_ g]] (- (count g))))
                    first)]
            (when-not m (throw (ex-info (str "no preopen maps " p) {})))
            (let [[h g] m rel (if (= g "/") (subs p 1) (subs p (min (count p) (inc (count g)))))]
                 (if (str/blank? rel) h (str h "/" rel)))))

(defn- endive-run
       "the frame [rid,\"endive\",\"run\",<jar>,<leg>,<capmap>,<cache>]: the jar's leg on endive's JIT (vs.host.endive-point
   run-point: its grant check against the capability map on file, the tier-2 JIT cache, endive's own WASI) -> the
   answer {exit, stdout, stderr, cache, machine, module_digest, key}"
       [{:keys [dirs]} rid [jar leg capmap cache]]
       (let [run-point (requiring-resolve 'vs.host.endive-point/run-point)
             hp (fn [p] (host-path dirs p))
             r (run-point (hp jar) (hp cache) {:leg (keyword leg) :capmap (hp capmap)})]
            (str "{\"t\":\"ans\",\"r\":" rid ",\"v\":{\"exit\":" (:exit r)
                 ",\"stdout\":" (json-str (:stdout r)) ",\"stderr\":" (json-str (:stderr r))
                 ",\"cache\":" (json-str (name (or (:cache r) :none))) ",\"machine\":" (json-str (str (:machine r)))
                 ",\"module_digest\":" (json-str (str (:module-digest r))) ",\"key\":" (json-str (str (:key r))) "}}\n")))

(defn- frame-op
       "one frame's json [rid family verb arg …] -> the answer line"
       [env cx sess-inst ^String json]
       (let [parts (mapv (fn [^String s] (let [t (str/trim s)] (if (str/starts-with? t "\"") (subs t 1 (dec (count t))) t)))
                         (str/split (subs json 1 (dec (count json))) #","))
             [rid family verb & args] parts]
            (try
             (cond
                 (and (= family "session") (= verb "delta")) (run-delta env cx sess-inst rid args)
                 (and (= family "endive") (= verb "run") (contains? (:serve env) "endive")) (endive-run env rid args)
                 :else (str "{\"t\":\"ans\",\"r\":" rid ",\"error\":\"no host serves op " family "/" verb "\"}\n"))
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

(defn- run-bridged
       "the plain posture with the bridge (--serve FAMILY…): a program that defines its own memory, its fd_write / fd_read /
   poll_oneoff shadowed by host functions — fd 1 cut into frames (each served by frame-op, its answer queued ahead of
   stdin) and passed-through bytes, fd 2 straight out, fd 0 the queued answers then stdin, a poll that waits on fd 0
   ready while answers are queued; every other call WASI's own, bounced through bridge_shim.wat"
       [{:keys [engine dirs envs rest] :as env} module]
       (let [store (w/wasmtime_store_new engine w/NULL w/NULL)
             cx (w/wasmtime_store_context store)
             err (w/wasmtime_context_set_wasi cx (wasi-config rest envs dirs))
             _ (when-not (w/null? err) (fail "configuring WASI" err nil))
             lk (w/wasmtime_linker_new engine)
             _ (w/wasmtime_linker_allow_shadowing lk true)
             err (w/wasmtime_linker_define_wasi lk)
             _ (when-not (w/null? err) (fail "defining WASI" err nil))
             ;; the bounce shim first, linked to WASI's own functions
             wat (slurp (clojure.java.io/resource "vs/host/bridge_shim.wat"))
             ^MemorySegment wb (w/alloc 16)
             err (w/wasmtime_wat2wasm (w/cstr wat) (long (count (.getBytes ^String wat "UTF-8"))) wb)
             _ (when-not (w/null? err) (fail "the bridge shim" err nil))
             [shim serr] (compile-module engine (.toArray (.reinterpret ^MemorySegment (.get wb ValueLayout/ADDRESS 8) (.get wb ValueLayout/JAVA_LONG 0)) ValueLayout/JAVA_BYTE))
             _ (when serr (die 1 "the bridge shim: " serr))
             si (w/alloc 16)
             trap (w/alloc 8)
             err (w/wasmtime_linker_instantiate lk cx shim si trap)
             _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap)))) (fail "instantiating the bridge shim" err (w/deref-ptr trap)))
             sx (fn [nm] (let [e (w/alloc 32)]
                              (when-not (w/wasmtime_instance_export_get cx si (w/cstr nm) (long (count nm)) e) (die 1 "the bridge shim exports no " nm))
                              e))
             ^MemorySegment smem (.reinterpret ^MemorySegment (w/wasmtime_memory_data cx (.asSlice ^MemorySegment (sx "memory") 8 16)) (* 129 65536))
             sw (.asSlice ^MemorySegment (sx "w") 8 16) sr (.asSlice ^MemorySegment (sx "r") 8 16) sp (.asSlice ^MemorySegment (sx "p") 8 16)
             CHUNK 8388608
             ^MemorySegment sargs (w/alloc (* 32 4)) ^MemorySegment sres (w/alloc 32) strap (w/alloc 8)
             bounce (fn [caller f a b c d]
                        (.fill sargs (byte 0))
                        (doseq [[k v] (map-indexed vector [a b c d])] (.set sargs ValueLayout/JAVA_INT (long (+ 8 (* 32 k))) (int v)))
                        (let [err (w/wasmtime_func_call (w/wasmtime_caller_context caller) f sargs 4 sres 1 strap)]
                             (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr strap))))
                                   (throw (ex-info (str "the bridge shim: " (emsg err (w/deref-ptr strap))) {})))
                             (long (.get sres ValueLayout/JAVA_INT 8))))
             gmem (fn ^MemorySegment [caller]
                      (let [^MemorySegment e (w/alloc 32)]
                           (when-not (w/wasmtime_caller_export_get caller (w/cstr "memory") 6 e)
                                     (throw (ex-info "the program exports no memory" {})))
                           (case (long (.get e ValueLayout/JAVA_BYTE 0))
                                 4 (.reinterpret ^MemorySegment (w/wasmtime_sharedmemory_data (.get e ValueLayout/ADDRESS 8)) 4294967296)
                                 3 (.reinterpret ^MemorySegment (w/wasmtime_memory_data (w/wasmtime_caller_context caller) (.asSlice e 8 16)) 4294967296)
                                 (throw (ex-info "the program's `memory` export is not a memory" {})))))
             u32 (fn [^MemorySegment m a] (Integer/toUnsignedLong (.get m ValueLayout/JAVA_INT_UNALIGNED (long a))))
             arg (fn [^MemorySegment a k] (Integer/toUnsignedLong (.get a ValueLayout/JAVA_INT (long (+ 8 (* 32 k))))))
             iov (fn [mem iovs n] (vec (for [k (range n)] [(u32 mem (+ iovs (* 8 k))) (u32 mem (+ iovs (* 8 k) 4))])))
             ^FileOutputStream stderr (FileOutputStream. FileDescriptor/err)
             acc (StringBuilder.)
             answers (java.util.ArrayDeque.)
             pump (fn []
                      (loop []
                            (let [s (str acc) i (.indexOf s "\u001b")]
                                 (cond
                                  (neg? i) (do (.write stdout (bytes-of s)) (.setLength acc 0))
                                  :else
                                  (do (when (pos? i) (.write stdout (bytes-of (subs s 0 i))) (.delete acc 0 i))
                                      (let [s (str acc)]
                                           (cond
                                            (and (< (count s) (count PREFIX)) (str/starts-with? PREFIX s)) nil
                                            (not (str/starts-with? s PREFIX)) (do (.write stdout (bytes-of (subs s 0 1))) (.delete acc 0 1) (recur))
                                            :else
                                            (let [e (.indexOf s ^String TERM (count PREFIX))]
                                                 (when-not (neg? e)
                                                           (let [json (subs s (count PREFIX) e)]
                                                                (.delete acc 0 (+ e (count TERM)))
                                                                (.flush stdout)
                                                                (doseq [b (bytes-of (frame-op env nil nil json))] (.addLast answers b))
                                                                (recur))))))))))
                      (.flush stdout))
             answer! (fn [results v] (let [^MemorySegment r (.reinterpret ^MemorySegment results 32)]
                                          (.set r ValueLayout/JAVA_BYTE 0 (byte 0)) (.set r ValueLayout/JAVA_INT 8 (int v))) w/NULL)
             guarded (fn [f] (fn [env* caller args nargs results nresults]
                                 (try (f caller (.reinterpret ^MemorySegment args (* 32 4)) results)
                                      (catch Throwable t
                                             (let [m (str "vs-jvm-host bridge: " (or (ex-message t) (str t)))
                                                   b (.getBytes m "UTF-8")]
                                                  (w/wasmtime_trap_new (w/cstr m) (long (alength b))))))))
             write-fn (guarded
                       (fn [caller a results]
                           (let [^MemorySegment mem (gmem caller) fd (arg a 0) vs (iov mem (arg a 1) (arg a 2)) nw (arg a 3)]
                                (case (long fd)
                                      1 (let [tot (reduce (fn [t [p l]] (.append acc (latin1 (.toArray (.asSlice mem (long p) (long l)) ValueLayout/JAVA_BYTE))) (+ t l)) 0 vs)]
                                             (pump)
                                             (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nw) (int tot)) (answer! results 0))
                                      2 (let [tot (reduce (fn [t [p l]] (.write stderr ^bytes (.toArray (.asSlice mem (long p) (long l)) ValueLayout/JAVA_BYTE)) (+ t l)) 0 vs)]
                                             (.flush stderr)
                                             (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nw) (int tot)) (answer! results 0))
                                      (loop [[[p l] & more] vs tot 0]
                                            (if (nil? p)
                                                (do (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nw) (int tot)) (answer! results 0))
                                                (let [n (min l CHUNK)]
                                                     (MemorySegment/copy mem (long p) smem 65536 (long n))
                                                     (.set smem ValueLayout/JAVA_INT 0 (int 65536)) (.set smem ValueLayout/JAVA_INT 4 (int n))
                                                     (let [e (bounce caller sw fd 0 1 8) got (u32 smem 8)]
                                                          (cond (and (not= e 0) (zero? tot)) (answer! results e)
                                                                (not= e 0) (do (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nw) (int tot)) (answer! results 0))
                                                                (< got l) (do (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nw) (int (+ tot got))) (answer! results 0))
                                                                :else (recur more (+ tot (long got))))))))))))
             read-fn (guarded
                      (fn [caller a results]
                          (let [^MemorySegment mem (gmem caller) fd (arg a 0) vs (iov mem (arg a 1) (arg a 2)) nr (arg a 3)]
                               (if (= fd 0)
                                   (let [[p l] (first vs)
                                         got (cond (or (nil? p) (zero? l)) 0
                                                   (pos? (.size answers))
                                                   (loop [k 0] (if (and (< k l) (pos? (.size answers)))
                                                                   (do (.set mem ValueLayout/JAVA_BYTE (long (+ p k)) (byte (.removeFirst answers))) (recur (inc k)))
                                                                   k))
                                                   :else (let [buf (byte-array l) r (.read System/in buf 0 (int l))]
                                                              (if (pos? r) (do (MemorySegment/copy (MemorySegment/ofArray buf) 0 mem (long p) (long r)) r) 0)))]
                                        (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nr) (int got)) (answer! results 0))
                                   (loop [[[p l] & more] vs tot 0]
                                         (if (nil? p)
                                             (do (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nr) (int tot)) (answer! results 0))
                                             (let [n (min l CHUNK)]
                                                  (.set smem ValueLayout/JAVA_INT 0 (int 65536)) (.set smem ValueLayout/JAVA_INT 4 (int n))
                                                  (let [e (bounce caller sr fd 0 1 8) got (u32 smem 8)]
                                                       (MemorySegment/copy smem 65536 mem (long p) (long got))
                                                       (cond (and (not= e 0) (zero? tot)) (answer! results e)
                                                             (not= e 0) (do (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nr) (int tot)) (answer! results 0))
                                                             (< got l) (do (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nr) (int (+ tot got))) (answer! results 0))
                                                             :else (recur more (+ tot (long got))))))))))))
             poll-fn (guarded
                      (fn [caller a results]
                          (let [^MemorySegment mem (gmem caller) in (arg a 0) out (arg a 1) n (arg a 2) nev (arg a 3)
                                ready0 (when (pos? (.size answers))
                                             (first (filter (fn [k] (and (= 1 (.get mem ValueLayout/JAVA_BYTE (long (+ in (* 48 k) 8))))
                                                                         (= 0 (u32 mem (+ in (* 48 k) 16)))))
                                                            (range n))))]
                               (if ready0
                                   (let [o (long out)]
                                        (MemorySegment/copy mem (long (+ in (* 48 ready0))) mem o 8)   ; userdata
                                        (.set mem ValueLayout/JAVA_SHORT_UNALIGNED (+ o 8) (short 0))
                                        (.set mem ValueLayout/JAVA_BYTE (+ o 10) (byte 1))
                                        (.set mem ValueLayout/JAVA_LONG_UNALIGNED (+ o 16) (long (.size answers)))
                                        (.set mem ValueLayout/JAVA_SHORT_UNALIGNED (+ o 24) (short 0))
                                        (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nev) (int 1))
                                        (answer! results 0))
                                   (do (when (> n 600) (throw (ex-info (str "poll_oneoff of " n " subscriptions") {})))
                                       (MemorySegment/copy mem (long in) smem 0 (long (* 48 n)))
                                       (let [e (bounce caller sp 0 32768 n 65528) k (u32 smem 65528)]
                                            (MemorySegment/copy smem 32768 mem (long out) (long (* 32 k)))
                                            (.set mem ValueLayout/JAVA_INT_UNALIGNED (long nev) (int k))
                                            (answer! results e)))))))
             _ (doseq [[nm f] [["fd_write" write-fn] ["fd_read" read-fn] ["poll_oneoff" poll-fn]]]
                      (let [err (w/wasmtime_linker_define_func lk (w/cstr "wasi_snapshot_preview1") 22 (w/cstr nm) (long (count nm)) (w/functype-i32 4)
                                                               (w/upcall f) w/NULL w/NULL)]
                           (when-not (w/null? err) (fail (str "shadowing " nm) err nil))))
             inst (w/alloc 16)
             trap (w/alloc 8)
             err (w/wasmtime_linker_instantiate lk cx module inst trap)
             _ (when (or (not (w/null? err)) (not (w/null? (w/deref-ptr trap)))) (fail "instantiating the program" err (w/deref-ptr trap)))]
            (let [rc (call-start cx inst)]
                 (pump)
                 rc)))

(defn run
      "runs the program; -> its exit status"
      [args]
      (let [{:keys [dirs envs rest template serve]} (parse-args args)
            ;; a host announces what it serves (vs.host/served reads VS_HOST_OPS); an explicit --env wins
            envs (cond-> envs
                   (and (seq serve) (not-any? (fn [^String e] (str/starts-with? e "VS_HOST_OPS=")) envs)) (conj (str "VS_HOST_OPS=" (str/join "," (sort serve))))
                   (and (seq serve) (not-any? (fn [^String e] (str/starts-with? e "VS_HOST=")) envs)) (conj "VS_HOST=jvm"))
            _ (when (empty? rest) (die 2 "usage: vs-jvm-host [--dir HOST::GUEST]… [--env NAME=VALUE]… [--template <builder.wasm>] [--serve endive] <program.wasm> [args…]"))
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
                (cond
                    mem (run-session {:engine engine :dirs dirs :envs envs :template template :rest rest} module
                                 (w/wasm_externtype_as_memorytype_const (:type mem)))
                    (seq serve) (run-bridged {:engine engine :dirs dirs :envs envs :serve serve :rest rest} module)
                    :else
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
