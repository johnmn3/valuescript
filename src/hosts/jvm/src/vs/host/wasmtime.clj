(ns vs.host.wasmtime
    "The wasmtime C API (45.0.1) over Java's FFM API (java.lang.foreign, final in JDK 22): the calls the JVM host makes,
   each through one shared downcall handle (call-handle), nothing else. Layouts are the C compiler's (sizeof / offsetof on the release's headers):
   wasmtime_extern_t 32 B with its union at +8 (kind u8 at +0), wasmtime_func_t 16 B, wasmtime_instance_t 16 B,
   wasm_byte_vec_t {size_t size; char *data} 16 B. The library is found by lib-path (VS_WASMTIME_LIB, WASMTIME_C_API,
   ~/.cache/vs-hosts, vs/.work/jvm-host); the first run on a machine with none pre-caches the release."
    (:import [java.lang.foreign Arena FunctionDescriptor Linker MemoryLayout MemorySegment SymbolLookup ValueLayout]
             [java.lang.invoke MethodHandle]
             [java.nio.file Path]))

(set! *warn-on-reflection* true)

(def ^:private ^Arena arena (Arena/global))
(def ^:private ^Linker linker (Linker/nativeLinker))

(def ^:private c-api-version "45.0.1")
(def ^:private c-api-name (str "wasmtime-v" c-api-version "-x86_64-linux-c-api"))
(def ^:private c-api-sha256 "641417c7b86324e3dd986cebd33da68e88963f2b7707a86551c366f178086d79") ;; src/term/hosts/c/build's
(def ^:private c-api-url
  (str "https://github.com/bytecodealliance/wasmtime/releases/download/v" c-api-version "/" c-api-name ".tar.xz"))

(defn- home [] (or (System/getenv "HOME") (System/getProperty "user.home")))

(defn- file? [^String p] (and p (.isFile (java.io.File. p))))

(defn- hex [^bytes b] (apply str (map #(format "%02x" (bit-and (int %) 0xff)) b)))

(defn- fetch-c-api!
  "pre-caches the wasmtime C API release once into <dir> (~/.cache/vs-hosts/<release>, the directory src/term/hosts/c/build
   fills too): download, check its sha256, unpack beside, rename into place. A concurrent first run that wins the rename
   is fine: the loser drops its copy."
  [^String dir]
  (let [parent (java.io.File. (.getParent (java.io.File. dir)))
        _ (.mkdirs parent)
        tmp (.toFile (java.nio.file.Files/createTempDirectory (.toPath parent) ".c-api-fetch"
                                                               (make-array java.nio.file.attribute.FileAttribute 0)))
        tarf (java.io.File. tmp "c-api.tar.xz")
        rm-tree! (fn [^java.io.File f] (doseq [^java.io.File x (reverse (file-seq f))] (.delete x)))]
    (binding [*out* *err*] (println (str "vs.host.wasmtime: pre-caching the wasmtime " c-api-version " C API into " dir)))
    (try
      (let [client (-> (java.net.http.HttpClient/newBuilder)
                       (.followRedirects java.net.http.HttpClient$Redirect/NORMAL) (.build))
            resp (.send client (.build (java.net.http.HttpRequest/newBuilder (java.net.URI. c-api-url)))
                        (java.net.http.HttpResponse$BodyHandlers/ofFile (.toPath tarf)))]
        (when-not (= 200 (.statusCode resp))
          (throw (ex-info (str "fetch " c-api-url ": HTTP " (.statusCode resp)) {})))
        (let [sha (hex (.digest (java.security.MessageDigest/getInstance "SHA-256")
                                (java.nio.file.Files/readAllBytes (.toPath tarf))))]
          (when-not (= sha c-api-sha256)
            (throw (ex-info (str "fetch " c-api-url ": sha256 " sha ", expected " c-api-sha256) {}))))
        (let [p (-> (ProcessBuilder. ^java.util.List (vector "tar" "-C" (.getPath tmp) "-xf" (.getPath tarf)))
                    (.inheritIO) (.start))]
          (when-not (zero? (.waitFor p)) (throw (ex-info "tar -xf of the C API release failed" {}))))
        (let [from (java.io.File. ^java.io.File tmp ^String c-api-name)]
          (when-not (or (.renameTo from (java.io.File. dir)) (file? (str dir "/lib/libwasmtime.so")))
            (throw (ex-info (str "could not move the C API into " dir) {})))))
      (finally (rm-tree! tmp)))))

(defn- lib-path
  "libwasmtime.so: VS_WASMTIME_LIB, else $WASMTIME_C_API/lib, else ~/.cache/vs-hosts/<release>/lib (shared with
   src/term/hosts/c/build), else the older vs/.work/jvm-host copy; when none is there, the first run pre-caches the release
   into ~/.cache/vs-hosts (sha256-checked) and uses it from then on."
  []
  (let [cache-dir (str (home) "/.cache/vs-hosts/" c-api-name)
        candidates [(System/getenv "VS_WASMTIME_LIB")
                    (some-> (System/getenv "WASMTIME_C_API") (str "/lib/libwasmtime.so"))
                    (str cache-dir "/lib/libwasmtime.so")
                    (str (System/getProperty "user.dir") "/../../../.work/jvm-host/" c-api-name "/lib/libwasmtime.so")]]
    (or (first (filter file? candidates))
        (do (fetch-c-api! cache-dir) (str cache-dir "/lib/libwasmtime.so")))))

(def ^:private ^SymbolLookup lookup
     (SymbolLookup/libraryLookup (Path/of ^String (lib-path) (into-array String [])) arena))

(def ^ValueLayout ptr ValueLayout/ADDRESS)
(def ^ValueLayout i64 ValueLayout/JAVA_LONG)
(def ^ValueLayout bool* ValueLayout/JAVA_BOOLEAN)

(defn arg
  "a pointer or integer argument as the long every binding takes: a segment's address, else the integer"
  ^long [x]
  (if (instance? MemorySegment x) (.address ^MemorySegment x) (long x)))

(def ^:private max-args 10)

(def ^:private register-args
  "integer/pointer parameters passed in registers on the supported conventions (SysV x86-64: 6; AAPCS64 and Apple
   arm64: 8); a parameter past these goes on the stack"
  6)

(defn calling-convention
  "the C calling convention of this JVM's platform when call-handle is sound on it, else nil: :sysv-x86-64 (Linux,
   macOS, the BSDs on x86-64) or :aapcs64 (Linux and macOS on aarch64). Windows x64 and every other platform: nil"
  []
  (let [arch (System/getProperty "os.arch") os (.toLowerCase ^String (System/getProperty "os.name"))]
    (when (and (== 8 (.byteSize ValueLayout/ADDRESS)) (not (.startsWith os "windows")))
      (case arch
        ("amd64" "x86_64") :sysv-x86-64
        "aarch64" :aapcs64
        nil))))

(def ^:private call-handle
  "THE downcall: one handle for every C function the host calls, (fn-address, long x 10) -> long.

   Why one handle is sound, and where: on SysV x86-64 and on AAPCS64 (Apple's arm64 variant included) every integer
   and pointer parameter travels in its own 64-bit register, or, past the registers, in an 8-byte stack slot the
   caller owns and pops; a callee reads only the parameters it declares, so the extra zero arguments are ignored; a
   narrower result is the low bits of the result register (bool* and JAVA_BYTE results are masked to them). It is NOT
   sound for float or double parameters or results (other registers), for structs by value, for variadic functions,
   or on Windows x64 or any other convention: defc refuses the first three at compile time and this handle refuses
   other platforms when it is first made, rather than ever calling wrongly. Narrow parameters (bool*, JAVA_BYTE) are
   passed zero-extended (0/1, 0-255), which both conventions accept; on Apple arm64 a narrow parameter on the stack
   would be packed, so defc also refuses a narrow parameter past the register parameters.

   One shape means one downcall stub and one set of method-handle adapters per JVM start, where a handle per
   signature made the JVM generate ~200 classes (receipts/track-a/ffm-classes.txt)."
  (delay
    (when-not (calling-convention)
      (throw (ex-info (str "vs.host.wasmtime: the shared downcall handle is only sound on SysV x86-64 and AAPCS64 "
                           "(Linux/macOS on x86-64 or aarch64); this JVM is " (System/getProperty "os.name") " "
                           (System/getProperty "os.arch") ". Give the bindings a handle per signature for this platform.")
                      {:os (System/getProperty "os.name") :arch (System/getProperty "os.arch")})))
    (.downcallHandle linker (FunctionDescriptor/of i64 (into-array MemoryLayout (repeat max-args i64)))
                     (into-array java.lang.foreign.Linker$Option []))))

(defn- sym ^MemorySegment [nm] (.orElseThrow (.find lookup nm)))

(def ^:private int-params '#{ptr i64 bool* ValueLayout/JAVA_BYTE})
(def ^:private narrow-params '#{bool* ValueLayout/JAVA_BYTE})

(defmacro ^:private defc
          "a C function as a Clojure fn of the same name (underscores kept), called through call-handle. Parameters: ptr,
   i64, bool* (passed 0/1) or ValueLayout/JAVA_BYTE (passed 0-255); result nil for void, ptr (a zero-length segment,
   as the ADDRESS layout gives), bool*, i64 or ValueLayout/JAVA_BYTE. Anything else (float, double, a struct) is
   refused here: such a function needs its own handle. Passing addresses as longs is safe here: every segment the host
   passes is a native pointer or from the global arena, never freed."
          [nm ret & args]
          (when (> (count args) max-args) (throw (ex-info (str nm ": more than " max-args " parameters") {})))
          (when-let [bad (seq (remove int-params args))]
            (throw (ex-info (str nm ": parameter types " (vec bad) " cannot go through the shared integer handle; give this function its own handle") {})))
          (when-not (contains? (conj int-params nil) ret)
            (throw (ex-info (str nm ": result type " ret " cannot come back through the shared integer handle; give this function its own handle") {})))
          (when (some narrow-params (drop register-args args))
            (throw (ex-info (str nm ": a bool*/JAVA_BYTE parameter past the first " register-args " would be on the stack, where Apple arm64 packs it; give this function its own handle") {})))
          (let [s (gensym "sym") xs (repeatedly (count args) gensym) r (gensym "r")
                conv (fn [t x] (case t
                                 bool* `(if ~x 1 0)
                                 ValueLayout/JAVA_BYTE `(bit-and (long ~x) 0xff)
                                 `(arg ~x)))
                call `(long (.invokeWithArguments ^MethodHandle @call-handle
                                                  ^java.util.List (list @~s ~@(map conv args xs)
                                                                        ~@(repeat (- max-args (count args)) 0))))]
               `(let [~s (delay (sym ~(str nm)))]
                     (defn ~nm [~@xs]
                       (let [~r ~call]
                         ~(case ret
                            nil nil
                            ptr `(MemorySegment/ofAddress ~r)
                            bool* `(not (zero? (bit-and ~r 0xff)))
                            i64 r
                            ValueLayout/JAVA_BYTE `(unchecked-byte ~r)))))))

(defc wasm_config_new ptr)
(defc wasmtime_config_wasm_threads_set nil ptr bool*)
(defc wasmtime_config_shared_memory_set nil ptr bool*)
(defc wasmtime_config_wasm_exceptions_set nil ptr bool*)
(defc wasmtime_config_async_stack_size_set nil ptr i64)
(defc wasmtime_config_max_wasm_stack_set nil ptr i64)
(defc wasmtime_config_cache_config_load ptr ptr ptr)
(defc wasm_engine_new_with_config ptr ptr)
(defc wasmtime_store_new ptr ptr ptr ptr)
(defc wasmtime_store_context ptr ptr)
(defc wasmtime_module_new ptr ptr ptr i64 ptr)
(defc wasi_config_new ptr)
(defc wasi_config_set_argv bool* ptr i64 ptr)
(defc wasi_config_set_env bool* ptr i64 ptr ptr)
(defc wasi_config_inherit_stdin nil ptr)
(defc wasi_config_inherit_stdout nil ptr)
(defc wasi_config_inherit_stderr nil ptr)
(defc wasi_config_preopen_dir bool* ptr ptr ptr i64 i64)
(defc wasmtime_context_set_wasi ptr ptr ptr)
(defc wasmtime_linker_new ptr ptr)
(defc wasmtime_linker_define_wasi ptr ptr)
(defc wasmtime_linker_instantiate ptr ptr ptr ptr ptr ptr)
(defc wasmtime_instance_export_get bool* ptr ptr ptr i64 ptr)
(defc wasmtime_func_call ptr ptr ptr ptr i64 ptr i64 ptr)
(defc wasmtime_error_exit_status bool* ptr ptr)
(defc wasmtime_error_message nil ptr ptr)
(defc wasm_trap_message nil ptr ptr)
;; the session posture (vs.host.jvm: a host-made memory, the stdio shim, the delta's install)
(defc wasmtime_linker_allow_shadowing nil ptr bool*)
(defc wasmtime_linker_define ptr ptr ptr ptr i64 ptr i64 ptr)
(defc wasmtime_linker_define_func ptr ptr ptr i64 ptr i64 ptr ptr ptr ptr)
(defc wasmtime_wat2wasm ptr ptr i64 ptr)
(defc wasmtime_sharedmemory_new ptr ptr ptr ptr)
(defc wasmtime_sharedmemory_data ptr ptr)
(defc wasmtime_module_imports nil ptr ptr)
(defc wasm_importtype_name ptr ptr)
(defc wasm_importtype_module ptr ptr)
(defc wasm_importtype_type ptr ptr)
(defc wasm_externtype_kind ValueLayout/JAVA_BYTE ptr)
(defc wasm_externtype_as_tabletype_const ptr ptr)
(defc wasm_externtype_as_memorytype_const ptr ptr)
(defc wasm_tabletype_limits ptr ptr)
(defc wasm_valtype_new ptr ValueLayout/JAVA_BYTE)
(defc wasm_valtype_vec_new nil ptr i64 ptr)
(defc wasm_functype_new ptr ptr ptr)
(defc wasmtime_caller_context ptr ptr)
(defc wasmtime_instance_new ptr ptr ptr ptr i64 ptr ptr)
(defc wasmtime_table_size i64 ptr ptr)
(defc wasmtime_table_grow ptr ptr ptr i64 ptr ptr)
(defc wasmtime_store_delete nil ptr)
;; the bridge in the plain posture (vs.host.jvm --serve): the program's own memory, a host func's trap
(defc wasmtime_caller_export_get bool* ptr ptr i64 ptr)
(defc wasmtime_memory_data ptr ptr ptr)
(defc wasmtime_trap_new ptr ptr i64)
;; the wasm-emitting backend's runner (vs.host.endive-wasm-run): precompiled modules, a captured stdout
(defc wasmtime_module_serialize ptr ptr ptr)
(defc wasmtime_module_deserialize ptr ptr ptr i64 ptr)
(defc wasmtime_module_deserialize_file ptr ptr ptr ptr)
(defc wasm_byte_vec_delete nil ptr)
(defc wasmtime_module_delete nil ptr)
(defc wasi_config_set_stdout_file bool* ptr ptr)

;; ── memory helpers ──
(def extern-func 0)
(def extern-sharedmemory 4)
(def NULL MemorySegment/NULL)

(defn alloc ^MemorySegment [n] (.allocate arena (long n) 8))
(defn cstr ^MemorySegment [^String s] (.allocateFrom arena s))
(defn cstrs
      "a char*[] of the strings"
      ^MemorySegment [ss]
      (let [^MemorySegment v (alloc (* 8 (max 1 (count ss))))]
           (doseq [[k s] (map-indexed vector ss)] (.setAtIndex v ValueLayout/ADDRESS (long k) (cstr s)))
           v))
(defn deref-ptr ^MemorySegment [^MemorySegment p] (.get p ValueLayout/ADDRESS 0))
(defn null? [^MemorySegment p] (zero? (.address p)))

(def kind-memory 3)   ; wasm_externkind_t of an import
(def kind-table 2)

(defn name-of
      "a wasm_name_t's bytes as a string (UTF-8)"
      [^MemorySegment nm]
      (let [^MemorySegment v (.reinterpret nm 16) n (.get v ValueLayout/JAVA_LONG 0) ^MemorySegment d (.get v ValueLayout/ADDRESS 8)]
           (String. ^bytes (.toArray (.reinterpret d n) ValueLayout/JAVA_BYTE) "UTF-8")))

(defn imports
      "a module's imports: [{:module :name :kind :type}] (:type the wasm_externtype_t*)"
      [module]
      (let [^MemorySegment v (alloc 16)]
           (wasmtime_module_imports module v)
           (let [n (.get v ValueLayout/JAVA_LONG 0) ^MemorySegment d (.reinterpret ^MemorySegment (.get v ValueLayout/ADDRESS 8) (* 8 (max 1 n)))]
                (vec (for [i (range n)]
                          (let [it (.getAtIndex d ValueLayout/ADDRESS (long i)) t (wasm_importtype_type it)]
                               {:module (name-of (wasm_importtype_module it)) :name (name-of (wasm_importtype_name it))
                                :kind (long (wasm_externtype_kind t)) :type t}))))))

(defn upcall
      "a C function pointer that calls f — wasmtime_func_callback_t's shape: (env caller args nargs results nresults) ->
   trap* (f answers a MemorySegment, NULL for none)"
      ^MemorySegment [f]
      (let [mt (java.lang.invoke.MethodType/methodType Object ^"[Ljava.lang.Class;" (into-array Class (repeat 6 Object)))
            h (.bindTo (.findVirtual (java.lang.invoke.MethodHandles/lookup) clojure.lang.IFn "invoke" mt) f)
            h (.asType h (java.lang.invoke.MethodType/methodType MemorySegment
                                                                 ^"[Ljava.lang.Class;" (into-array Class [MemorySegment MemorySegment MemorySegment Long/TYPE MemorySegment Long/TYPE])))
            fd (FunctionDescriptor/of ptr (into-array MemoryLayout [ptr ptr ptr i64 ptr i64]))]
           (.upcallStub linker ^MethodHandle h ^FunctionDescriptor fd arena (into-array java.lang.foreign.Linker$Option []))))

(defn functype-i32
      "(i32 x n) -> i32"
      [n]
      (let [^MemorySegment ps (alloc (* 8 n)) ^MemorySegment rs (alloc 8) pv (alloc 16) rv (alloc 16)]
           (dotimes [i n] (.setAtIndex ps ValueLayout/ADDRESS (long i) ^MemorySegment (wasm_valtype_new (byte 0))))
           (.setAtIndex rs ValueLayout/ADDRESS 0 ^MemorySegment (wasm_valtype_new (byte 0)))
           (wasm_valtype_vec_new pv (long n) ps)
           (wasm_valtype_vec_new rv 1 rs)
           (wasm_functype_new pv rv)))

(defn message
      "an error's (or a trap's) message"
      [f err]
      (let [^MemorySegment v (alloc 16)]
           (f err v)
           (let [n (.get v ValueLayout/JAVA_LONG 0) ^MemorySegment d (.get v ValueLayout/ADDRESS 8)]
                (String. ^bytes (.toArray (.reinterpret d n) ValueLayout/JAVA_BYTE) "UTF-8"))))
