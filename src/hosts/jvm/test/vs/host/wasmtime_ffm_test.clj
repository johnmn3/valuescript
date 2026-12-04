(ns vs.host.wasmtime-ffm-test
  "vs.host.wasmtime's shared downcall handle, live: libwasmtime found without VS_WASMTIME_LIB, real C calls through
   the one (fn-address, long x 10) -> long handle (pointer, integer, byte and bool parameters and results), and the
   guard: defc refuses what the handle cannot carry (float/double, structs, too many parameters, a narrow parameter
   on the stack), and the handle is only made on SysV x86-64 / AAPCS64.
     cd src/hosts/jvm && clojure -M:wasmtime-ffm-test"
  (:require [clojure.test :refer [deftest is testing run-tests]]
            [vs.host.wasmtime :as w])
  (:import [java.lang.foreign MemorySegment ValueLayout]))

(defn- defc-refusal
  "the message defc throws expanding (defc nm ret & args), or nil when it expands"
  [ret & args]
  (try (apply @#'w/defc nil nil 'probe ret args) nil
       (catch clojure.lang.ExceptionInfo e (ex-message e))))

(deftest the-guard-refuses-what-one-integer-handle-cannot-carry
  (testing "accepted shapes expand"
    (is (nil? (defc-refusal 'ptr 'ptr 'i64 'bool* 'ValueLayout/JAVA_BYTE)))
    (is (nil? (defc-refusal nil)))
    (is (nil? (defc-refusal 'i64 'ptr 'ptr 'ptr 'ptr 'ptr 'ptr 'ptr 'ptr 'ptr 'ptr))))
  (testing "float and double parameters or results, and structs, need their own handle"
    (is (re-find #"parameter types \[ValueLayout/JAVA_FLOAT\]" (defc-refusal 'ptr 'ptr 'ValueLayout/JAVA_FLOAT)))
    (is (re-find #"parameter types \[ValueLayout/JAVA_DOUBLE\]" (defc-refusal nil 'ValueLayout/JAVA_DOUBLE)))
    (is (re-find #"result type ValueLayout/JAVA_DOUBLE" (defc-refusal 'ValueLayout/JAVA_DOUBLE 'ptr)))
    (is (re-find #"parameter types \[some-struct\]" (defc-refusal nil 'some-struct))))
  (testing "more than 10 parameters"
    (is (re-find #"more than 10 parameters" (apply defc-refusal 'ptr (repeat 11 'ptr)))))
  (testing "a narrow parameter past the register parameters (Apple arm64 packs stack slots)"
    (is (nil? (defc-refusal nil 'ptr 'ptr 'ptr 'ptr 'ptr 'bool*)))
    (is (re-find #"past the first 6" (defc-refusal nil 'ptr 'ptr 'ptr 'ptr 'ptr 'ptr 'bool*)))
    (is (re-find #"past the first 6" (defc-refusal nil 'ptr 'ptr 'ptr 'ptr 'ptr 'ptr 'ptr 'ValueLayout/JAVA_BYTE)))))

(deftest the-handle-is-made-only-on-a-sound-convention
  (let [arch (System/getProperty "os.arch") os (System/getProperty "os.name")]
    (is (= (cond (.startsWith (.toLowerCase ^String os) "windows") nil
                 (#{"amd64" "x86_64"} arch) :sysv-x86-64
                 (= "aarch64" arch) :aapcs64)
           (w/calling-convention)))
    (testing "and on this box it is one, so the delay realizes"
      (is (some? (w/calling-convention)))
      (is (some? @@#'w/call-handle)))))

(deftest libwasmtime-is-found-without-setup
  (let [p (@#'w/lib-path)]
    (is (.isFile (java.io.File. ^String p)))
    (when-not (System/getenv "VS_WASMTIME_LIB")
      (testing "with no VS_WASMTIME_LIB, from WASMTIME_C_API or the shared ~/.cache/vs-hosts copy"
        (is (re-find #"(/\.cache/vs-hosts/wasmtime-v45\.0\.1-x86_64-linux-c-api/|^.+/)lib/libwasmtime\.so$" p))))))

(deftest real-calls-through-the-shared-handle
  (let [wat "(module (import \"m\" \"mem\" (memory 1)) (import \"m\" \"tab\" (table 2 funcref)) (func (export \"f\") (result i32) i32.const 42))"
        vec (w/alloc 16)
        err (w/wasmtime_wat2wasm (w/cstr wat) (long (count (.getBytes ^String wat "UTF-8"))) vec)]
    (is (w/null? err) "wat2wasm: a pointer and an integer in, a pointer (NULL) out")
    (let [n (.get ^MemorySegment vec ValueLayout/JAVA_LONG 0)
          data (.get ^MemorySegment vec ValueLayout/ADDRESS 8)
          cfg (w/wasm_config_new)
          _ (w/wasmtime_config_wasm_threads_set cfg true)          ; a bool parameter
          engine (w/wasm_engine_new_with_config cfg)
          out (w/alloc 8)
          merr (w/wasmtime_module_new engine data n out)
          module (w/deref-ptr out)
          ims (w/imports module)]                                  ; byte results (wasm_externtype_kind)
      (is (pos? n))
      (is (w/null? merr))
      (is (not (w/null? module)))
      (is (= [["m" "mem" w/kind-memory] ["m" "tab" w/kind-table]] (mapv (juxt :module :name :kind) ims)))
      (testing "a byte parameter (wasm_valtype_new) and pointer results"
        (is (not (w/null? (w/functype-i32 2)))))
      (w/wasm_byte_vec_delete vec)
      (w/wasmtime_module_delete module))))

(defn -main [& _]
  (let [{:keys [fail error]} (run-tests 'vs.host.wasmtime-ffm-test)]
    (shutdown-agents)
    (System/exit (if (zero? (+ fail error)) 0 1))))
