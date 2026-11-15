;; LANE INTEROP-2 — interop with modules that ship no WIT and no source: the four vs/test/vs/wasm/polyglot/raw/ modules
;; (one C library built by clang and by emscripten, its Rust and Go twins built by cargo and tinygo), called through the
;; bindings vs.wasm.recognize generated for them (polyglot/raw/regen: wasm2wat → vs.wasm.parse → the named patterns →
;; vs.wasm.recognize/bindings-source). Each bindings namespace is the module's raw :require-wasm with :bind holding every
;; recovered core signature — checked by the compiler against the module — and a wrapper per export marshaling what was
;; recognized: a C string from a VS string (:param/c-string), a (pointer, length) buffer from a byte vector
;; (:param/ptr-len), a static string read back (:result/static-string), an allocated C string read back and freed
;; (:result/c-string). What was not recognized passes raw — and is read here by hand, as a programmer would.
(ns wasm-recognized-calls-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.cabi :as cabi]
            [wasm.polyglot.raw.strings-clang-bindings :as clang]
            [wasm.polyglot.raw.strings-emcc-bindings :as emcc]
            [wasm.polyglot.raw.strings-rust-bindings :as rust]
            [wasm.polyglot.raw.strings-go-bindings :as go]))

(defn- recognized? [report pattern subject]
  (boolean (some (fn [e] (and (= pattern (:pattern e)) (= subject (:subject e)))) report)))

(deftest c-strings-in
  (testing "count_vowels takes a C string in every build (:param/c-string, inferred from each body)"
    (is (= 5 (clang/count_vowels "education")))
    (is (= 5 (emcc/count_vowels "education")))
    (is (= 5 (rust/count_vowels "education")))
    (is (= 5 (go/count_vowels "education")))
    (is (= 0 (clang/count_vowels "")))
    (is (= 1 (go/count_vowels "héllo wörld"))))
  (testing "the report says how it knew"
    (is (recognized? clang/report :param/c-string "count_vowels param 0"))
    (is (recognized? rust/report :param/c-string "count_vowels param 0"))))

(deftest buffers-in
  (testing "sum_bytes takes (pointer, length): one VS argument, a byte vector or a string's bytes"
    (is (= 256 (clang/sum_bytes [1 2 3 250])))
    (is (= 256 (emcc/sum_bytes [1 2 3 250])))
    (is (= 256 (rust/sum_bytes [1 2 3 250])))
    (is (= 256 (go/sum_bytes [1 2 3 250])))
    (is (= 0 (clang/sum_bytes [])))
    (is (= 294 (rust/sum_bytes "abc")))))

(deftest strings-out
  (testing "an allocated C string recognized (emscripten, Go: the NUL stored into the allocator's result) — read back"
    (is (= "HELLO" (emcc/shout "hello")))
    (is (= "HELLO" (go/shout "hello")))
    (is (recognized? emcc/report :result/c-string "shout")))
  (testing "not recognized (clang inlined its allocator; Rust allocates in a callee) — a raw pointer, read by hand"
    (is (= "HELLO" (cabi/read-c-string clang/ops (clang/shout "hello"))))
    (is (= "HELLO" (cabi/read-c-string rust/ops (rust/shout "hello"))))
    (is (recognized? clang/report :gap/unrecognized-result "shout"))
    (is (recognized? rust/report :gap/unrecognized-result "shout")))
  (testing "a static string (:result/static-string, exact: the body is one constant into a data string)"
    (is (= "hello from C" (clang/greeting)))
    (is (= "hello from C" (emcc/greeting)))))

(deftest sixty-four-bit-results
  (testing "fib answers a u64; the binding gets it whole (THE LINK's box-i64: the Long it is, past i32 and past 2^53)"
    (is (= 2880067194370816120 (clang/fib 90)))
    (is (= 2880067194370816120 (emcc/fib 90)))
    (is (= 2880067194370816120 (rust/fib 90)))
    (is (= 2880067194370816120 (go/fib 90)))
    (is (= 55 (go/fib 10)))))
