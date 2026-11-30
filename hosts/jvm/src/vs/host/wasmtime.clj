(ns vs.host.wasmtime
    "The wasmtime C API (45.0.1) over Java's FFM API (java.lang.foreign, final in JDK 22): the calls the JVM host makes,
   each through one shared downcall handle (call-handle), nothing else. Layouts are the C compiler's (sizeof / offsetof on the release's headers):
   wasmtime_extern_t 32 B with its union at +8 (kind u8 at +0), wasmtime_func_t 16 B, wasmtime_instance_t 16 B,
   wasm_byte_vec_t {size_t size; char *data} 16 B. The library is VS_WASMTIME_LIB, else the release `fetch` unpacked
   under vs/.work/jvm-host/."
    (:import [java.lang.foreign Arena FunctionDescriptor Linker MemoryLayout MemorySegment SymbolLookup ValueLayout]
             [java.lang.invoke MethodHandle]
             [java.nio.file Path]))

(set! *warn-on-reflection* true)

(def ^:private ^Arena arena (Arena/global))
(def ^:private ^Linker linker (Linker/nativeLinker))

(defn- lib-path []
       (or (System/getenv "VS_WASMTIME_LIB")
           (str (System/getProperty "user.dir") "/../../.work/jvm-host/wasmtime-v45.0.1-x86_64-linux-c-api/lib/libwasmtime.so")))

(def ^:private ^SymbolLookup lookup
     (SymbolLookup/libraryLookup (Path/of ^String (lib-path) (into-array String [])) arena))

(def ^ValueLayout ptr ValueLayout/ADDRESS)
(def ^ValueLayout i64 ValueLayout/JAVA_LONG)
(def ^ValueLayout bool* ValueLayout/JAVA_BOOLEAN)

(defn arg
  "a downcall argument as the long every binding takes: a pointer's address, a bool as 0/1, an integer as itself (the
   SysV ABI passes all three in an integer register; the callee reads the width it declares)"
  ^long [x]
  (cond (instance? MemorySegment x) (.address ^MemorySegment x)
        (instance? Boolean x) (if x 1 0)
        :else (long x)))

(def ^:private max-args 10)

(def ^:private call-handle
  "THE downcall: one handle for every C function the host calls, (fn-address, long x 10) -> long. The SysV x86-64 ABI
   makes that sound for functions of up to 10 integer/pointer parameters: the callee reads the registers and stack
   slots it declares and ignores the rest (the caller owns and pops the stack), and a narrower result is the low bits
   of rax. One shape means one downcall stub and one set of method-handle adapters per JVM start, where a handle per
   signature made the JVM generate ~200 classes (receipts/track-a/ffm-classes.txt)."
  (delay (.downcallHandle linker (FunctionDescriptor/of i64 (into-array MemoryLayout (repeat max-args i64)))
                          (into-array java.lang.foreign.Linker$Option []))))

(defn- sym ^MemorySegment [nm] (.orElseThrow (.find lookup nm)))

(defmacro ^:private defc
          "a C function as a Clojure fn of the same name (underscores kept), called through call-handle: ret nil for void,
   ptr (a zero-length segment, as the ADDRESS layout gives), bool*, i64 or ValueLayout/JAVA_BYTE. Safe to pass
   addresses as longs here: every segment the host passes is a native pointer or from the global arena, never freed."
          [nm ret & args]
          (when (> (count args) max-args) (throw (ex-info (str nm ": more than " max-args " parameters") {})))
          (let [s (gensym "sym") xs (repeatedly (count args) gensym) r (gensym "r")
                call `(long (.invokeWithArguments ^MethodHandle @call-handle
                                                  ^java.util.List (list @~s ~@(map (fn [x] `(arg ~x)) xs)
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
;; compile settings (endive-wasm-run's -Dvs.wasmtime.compile): wasmtime_strategy_t, wasmtime_opt_level_t and wasmtime_regalloc_algorithm_t are uint8_t
(defc wasmtime_config_strategy_set nil ptr i64)
(defc wasmtime_config_cranelift_opt_level_set nil ptr i64)
(defc wasmtime_config_cranelift_regalloc_algorithm_set nil ptr i64)
(defc wasmtime_config_parallel_compilation_set nil ptr bool*)
(defc wasmtime_pooling_allocation_config_new ptr)
(defc wasmtime_pooling_allocation_config_total_memories_set nil ptr i64)
(defc wasmtime_pooling_allocation_config_total_tables_set nil ptr i64)
(defc wasmtime_pooling_allocation_config_total_stacks_set nil ptr i64)
(defc wasmtime_pooling_allocation_config_total_core_instances_set nil ptr i64)
(defc wasmtime_pooling_allocation_strategy_set nil ptr ptr)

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
