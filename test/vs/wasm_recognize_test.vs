;; vs-test-timeout: 300
;; vs.wasm.recognize — interop with a module that ships no WIT and no source (LANE INTEROP-2, capability 1): its WAT
;; read by vs.wasm.parse (wat->vs-window :plain) and matched against named patterns, each :exact (declared structure)
;; or :inferred (a heuristic's reading of a function body), what no pattern recognizes reported as a :gap/… entry.
;; Every pattern has its own module below, hand-written WAT in wasm2wat's folded form; then the four real fixtures
;; (vs/test/vs/wasm/polyglot/raw/: clang, emscripten, Rust, Go) and the bindings their recognition generates. The calls
;; through those bindings are wasm_recognized_calls_test.vs's.
(ns wasm-recognize-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string]
            [vs.wasm.recognize :as r]))

(defn- rec [wat] (r/recognize wat))
(defn- has? [x pattern subject confidence]
  (boolean (some (fn [e] (and (= pattern (:pattern e)) (= subject (:subject e)) (= confidence (:confidence e)))) (:report x))))
(defn- patterns [x] (set (map :pattern (:report x))))

(defn- fixture [f]
  (try (slurp (str "vs/test/vs/wasm/polyglot/raw/" f))
       (catch Exception e (slurp (str "test/vs/wasm/polyglot/raw/" f)))))

;; ---------------------------------------------------------------------------
;; the module-level patterns, one module each
;; ---------------------------------------------------------------------------

(def plain-wat
  "(module (memory $memory 1) (export \"memory\" (memory $memory))
     (func $add (export \"add\") (param $p0 i32) (param $p1 i32) (result i32) (i32.add (local.get $p0) (local.get $p1))))")

(deftest export-and-memory
  (let [x (rec plain-wat)]
    (is (has? x :export/function "add" :exact))
    (is (= {:params [:i32 :i32] :results [:i32]} (get-in x [:functions "add" :signature])))
    (is (has? x :memory/exported "memory" :exact))
    (is (has? x :gap/no-allocator "allocator" :exact)))
  (testing "no memory export: a gap"
    (is (has? (rec "(module (func $f (export \"f\") (result i32) (i32.const 1)))") :gap/no-memory-export "memory" :exact))))

(deftest allocators
  (is (has? (rec "(module (memory 1) (export \"memory\" (memory 0))
                   (func $malloc (export \"malloc\") (param i32) (result i32) (local.get 0))
                   (func $free (export \"free\") (param i32)))")
            :allocator/malloc-free "malloc, free" :exact))
  (is (has? (rec "(module (memory 1) (export \"memory\" (memory 0))
                   (func $alloc (export \"alloc\") (param i32) (result i32) (local.get 0))
                   (func $dealloc (export \"dealloc\") (param i32 i32)))")
            :allocator/alloc-dealloc "alloc, dealloc" :exact))
  (is (has? (rec "(module (memory 1) (export \"memory\" (memory 0))
                   (func $r (export \"cabi_realloc\") (param i32 i32 i32 i32) (result i32) (local.get 3)))")
            :allocator/cabi-realloc "cabi_realloc" :exact))
  (testing "a name with the wrong type is not the pattern"
    (let [x (rec "(module (memory 1) (export \"memory\" (memory 0))
                   (func $malloc (export \"malloc\") (param i64) (result i32) (i32.const 0))
                   (func $free (export \"free\") (param i32)))")]
      (is (not (contains? (patterns x) :allocator/malloc-free)))
      (is (has? x :gap/no-allocator "allocator" :exact)))))

(deftest reactor-wit-imports-and-toolchains
  (is (has? (rec "(module (func $i (export \"_initialize\")))") :reactor/initialize "_initialize" :exact))
  (let [x (rec "(module (memory 1) (export \"memory\" (memory 0))
                 (func $u (export \"vs:shapes/api@0.1.0#upper\") (param i32 i32) (result i32) (local.get 0))
                 (func $p (export \"cabi_post_vs:shapes/api@0.1.0#upper\") (param i32)))")]
    (is (has? x :abi/wit-bindgen "vs:shapes/api@0.1.0" :exact))
    (is (= ["upper"] (:functions (first (filter (fn [e] (= :abi/wit-bindgen (:pattern e))) (:report x)))))))
  (is (has? (rec "(module (import \"env\" \"log\" (func $log (param i32))) (func $f (export \"f\")))")
            :gap/imports "env/log" :exact))
  (is (has? (rec "(module (func $a (export \"emscripten_stack_get_current\") (result i32) (i32.const 0)))")
            :toolchain/emscripten "emscripten_stack_get_current" :exact))
  (is (has? (rec "(module (global $__stack_pointer (mut i32) (i32.const 65536)) (func $f (export \"f\")))")
            :toolchain/wasm-ld "__stack_pointer" :exact))
  (is (has? (rec "(module (func $runtime.alloc (result i32) (i32.const 0)) (func $f (export \"f\") (result i32) (call $runtime.alloc)))")
            :toolchain/tinygo "runtime.*" :exact)))

(deftest data-strings
  (let [x (rec "(module (memory 1) (export \"memory\" (memory 0))
                 (data (i32.const 1024) \"hello\\00world, too\\00\\01\\02ab\\00\")
                 (data (i32.const 2048) \"at the end\")
                 (data (i32.const 3000) \"then covered\") (data (i32.const 3012) \"\\05\"))")]
    (testing "a NUL-terminated run of four printable bytes or more, at its address"
      (is (has? x :data/string "1024" :exact))
      (is (has? x :data/string "1030" :exact))
      (is (not (has? x :data/string "1043" :exact))))
    (testing "a run that ends its segment: terminated by the zeroed memory past it — unless another segment covers that byte"
      (is (has? x :data/string "2048" :exact))
      (is (not (has? x :data/string "3000" :exact))))))

;; ---------------------------------------------------------------------------
;; the function patterns: params and results
;; ---------------------------------------------------------------------------

(def fn-wat
  "(module (memory 1) (export \"memory\" (memory 0))
     (data (i32.const 1024) \"static text\\00\")
     (func $malloc (export \"malloc\") (param $n i32) (result i32) (i32.const 4096))
     (func $free (export \"free\") (param $p i32))
     (func $strlen (export \"strlen\") (param $p0 i32) (result i32) (local $l1 i32)
       (block $B0 (loop $L1 (br_if $B0 (i32.eqz (i32.load8_u (i32.add (local.get $p0) (local.get $l1)))))
         (local.set $l1 (i32.add (local.get $l1) (i32.const 1))) (br $L1)))
       (local.get $l1))
     (func $len2 (export \"len2\") (param $p0 i32) (result i32) (call $strlen (local.get $p0)))
     (func $sum (export \"sum\") (param $p0 i32) (param $p1 i32) (result i32) (local $l2 i32) (local $l3 i32)
       (block $B0 (loop $L1 (br_if $B0 (i32.ge_u (local.get $l3) (local.get $p1)))
         (local.set $l2 (i32.add (local.get $l2) (i32.load8_u (i32.add (local.get $p0) (local.get $l3)))))
         (local.set $l3 (i32.add (local.get $l3) (i32.const 1))) (br $L1)))
       (local.get $l2))
     (func $twice (export \"twice\") (param $p0 i32) (result i32) (i32.mul (local.get $p0) (i32.const 2)))
     (func $peek (export \"peek\") (param $p0 i32) (result i32) (i32.load (local.get $p0)))
     (func $text (export \"text\") (result i32) (i32.const 1024))
     (func $dup (export \"dup\") (param $p0 i32) (result i32) (local $l1 i32)
       (local.set $l1 (call $malloc (i32.const 2)))
       (i32.store8 (local.get $l1) (i32.const 65))
       (i32.store8 offset=1 (local.get $l1) (i32.const 0))
       (local.get $l1))
     (func $buf (export \"buf\") (result i32) (local $l0 i32)
       (local.set $l0 (call $malloc (i32.const 8)))
       (local.get $l0))
     (func $wide (export \"wide\") (param $p0 i64) (result i64) (local.get $p0)))")

(deftest params-and-results
  (let [x (rec fn-wat)]
    (testing ":param/c-string — a byte load from the param in a loop (inferred), followed into a callee"
      (is (has? x :param/c-string "strlen param 0" :inferred))
      (is (has? x :param/c-string "len2 param 0" :inferred)))
    (testing ":param/ptr-len — a byte load in a loop the other param bounds (inferred)"
      (is (has? x :param/ptr-len "sum params 0,1" :inferred))
      (is (not (has? x :gap/unrecognized-param "sum param 1" :exact))))
    (testing ":param/integer — never an address, never passed on (inferred); a load's address unrecognized (a gap)"
      (is (has? x :param/integer "twice param 0" :inferred))
      (is (has? x :gap/unrecognized-param "peek param 0" :exact)))
    (testing "results: a static string (exact), an allocated C string, an allocated pointer (inferred), else a gap"
      (is (has? x :result/static-string "text" :exact))
      (is (has? x :result/c-string "dup" :inferred))
      (is (has? x :result/allocated "buf" :inferred))
      (is (has? x :gap/unrecognized-result "peek" :exact)))
    (testing ":signature/i64 — exact, from the type section"
      (is (has? x :signature/i64 "wide" :exact)))
    (testing "the allocator's own exports are not marshaled"
      (is (true? (get-in x [:functions "malloc" :internal?])))
      (is (false? (get-in x [:functions "sum" :internal?]))))))

(deftest the-report-as-text
  (let [t (r/report-text (rec fn-wat))
        lines (clojure.string/split-lines t)]
    (is (some (fn [l] (= l "inferred  param/ptr-len  sum params 0,1 — param 0 is read a byte at a time in a loop bounded by param 1")) lines))
    (testing "the gaps last"
      (is (clojure.string/includes? (last lines) "gap/")))))

;; ---------------------------------------------------------------------------
;; the real fixtures: one C library built four ways
;; ---------------------------------------------------------------------------

(deftest clang-module
  (let [x (rec (fixture "strings-clang.wat"))]
    (is (has? x :allocator/malloc-free "malloc, free" :exact))
    (is (has? x :toolchain/wasm-ld "__stack_pointer" :exact))
    (is (has? x :data/string "1024" :exact))
    (is (has? x :param/c-string "count_vowels param 0" :inferred))
    (is (has? x :param/c-string "shout param 0" :inferred))
    (is (has? x :param/ptr-len "sum_bytes params 0,1" :inferred))
    (is (has? x :result/static-string "greeting" :exact))
    (is (has? x :signature/i64 "fib" :exact))
    (is (has? x :param/integer "fib param 0" :inferred))
    (testing "clang inlined its bump allocator into shout: the result is reported, not guessed"
      (is (has? x :gap/unrecognized-result "shout" :exact)))))

(deftest emscripten-module
  (let [x (rec (fixture "strings-emcc.wat"))]
    (is (has? x :reactor/initialize "_initialize" :exact))
    (is (has? x :toolchain/emscripten "emscripten_stack_get_current" :exact))
    (is (has? x :result/c-string "shout" :inferred))
    (is (has? x :result/static-string "greeting" :exact))
    (is (has? x :param/ptr-len "sum_bytes params 0,1" :inferred))
    (is (not (has? x :param/ptr-len "sum_bytes params 1,0" :inferred)))))

(deftest rust-and-go-modules
  (let [rs (rec (fixture "strings-rust.wat"))
        go (rec (fixture "strings-go.wat"))]
    (testing "Rust: alloc / dealloc (ptr, len), the params read through the callees std calls"
      (is (has? rs :allocator/alloc-dealloc "alloc, dealloc" :exact))
      (is (has? rs :param/c-string "count_vowels param 0" :inferred))
      (is (has? rs :param/ptr-len "sum_bytes params 0,1" :inferred))
      (is (has? rs :gap/unrecognized-result "shout" :exact)))
    (testing "Go (tinygo): a reactor, alloc / dealloc (ptr), tinygo's runtime names"
      (is (has? go :reactor/initialize "_initialize" :exact))
      (is (has? go :toolchain/tinygo "runtime.*" :exact))
      (is (has? go :param/ptr-len "sum_bytes params 0,1" :inferred))
      (is (has? go :result/c-string "shout" :inferred)))))

(deftest the-bindings
  (let [src (r/bindings-source (rec (fixture "strings-clang.wat")) {:ns "my.strings" :from "lib/strings.wasm"})]
    (testing "the raw module, every recovered core signature in :bind — the compiler checks each against the module"
      (is (clojure.string/includes? src "(:require-wasm [my.strings.raw :as raw :from \"lib/strings.wasm\""))
      (is (clojure.string/includes? src "raw.sum_bytes [i32 i32 -> i32]"))
      (is (clojure.string/includes? src "raw.fib [i32 -> i64]")))
    (testing "the wrappers marshal what was recognized"
      (is (clojure.string/includes? src "(defn count_vowels"))
      (is (clojure.string/includes? src "(cabi/c-string! ops alloc a0)"))
      (is (clojure.string/includes? src "(cabi/bytes! ops alloc a0)"))
      (is (clojure.string/includes? src "(cabi/read-c-string ops r)")))
    (testing "the allocator itself gets no wrapper; the report rides along as data"
      (is (not (clojure.string/includes? src "(defn malloc")))
      (is (clojure.string/includes? src "(def report '[")))))
