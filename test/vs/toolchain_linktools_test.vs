(ns toolchain-linktools-test
  "THE LINK's file tools' libraries (vs/toolchain/README.md, \"THE LINK's file tools\"): vs.toolchain.sha256,
   vs.toolchain.corpus (Python's integer-literal rule, member-src.py's forms and dropdel.py's tokens, the string index),
   vs.toolchain.text, vs.toolchain.stream, vs.toolchain.validate and vs.toolchain.code. The expected values were
   computed independently (sha256sum; Python's re and member-src.py over the same text; wasm-validate --enable-all over
   the fixture modules). Fixtures are read relative to the working directory: the suite runs from the repository root
   (vs/.vs-test-receipt.json), and from vs/ too."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.sha256 :as sha256]
            [vs.toolchain.corpus :as corpus]
            [vs.toolchain.text :as text]
            [vs.toolchain.stream :as stream]
            [vs.toolchain.validate :as validate]
            [vs.toolchain.code :as code]))

(defn- fixture [f]
  (try (slurp (str "vs/toolchain/fixtures/linktools/" f))
       (catch Exception e (slurp (str "toolchain/fixtures/linktools/" f)))))

(defn- fixture-bin
  "the fixture's bytes as a binary (the core's value, slurp-bytes)"
  [f]
  (try (slurp-bytes (str "vs/toolchain/fixtures/linktools/" f))
       (catch Exception e (slurp-bytes (str "toolchain/fixtures/linktools/" f)))))

(defn- a-times [n] (apply str (repeat n "a")))

(deftest sha256
  (is (= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" (sha256/hex "abc")))
  (is (= "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" (sha256/hex "")))
  (testing "the padding's edges: one block (55), two blocks (56), a full block (64)"
    (is (= "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318" (sha256/hex (a-times 55))))
    (is (= "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a" (sha256/hex (a-times 56))))
    (is (= "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb" (sha256/hex (a-times 64)))))
  (testing "a binary is hashed in place: the same digest as its byte string's"
    (is (= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" (sha256/hex (binary 97 98 99))))
    (is (= "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" (sha256/hex (binary))))
    (is (= (sha256/hex (fixture "modules/add.wasm")) (sha256/hex (fixture-bin "modules/add.wasm"))))))

(deftest integer-literals
  (testing "(?<![\\w.\\-])-?\\d+(?![\\w.]) over UTF-8 bytes, the values in [0, 2^31)"
    (is (= [1 65536 65536 8 9 10 2147483647]
           (corpus/reduce-integers "(+ 1 -2 x3 4.5 65536 a-7 (f 0065536) \"8\" §9 10→ 3³ 2147483648 2147483647)"
                                   conj [])))))

(def ^:private forms-source
  "(ns demo) ; a comment (defn hidden [])
(defn ^:private foo [x] (str \"a b\" \\( x)) ;; trailing
\"top-level string (def skipped 1)\"
(def ^{:doc \"d\"} bar 2)
(defmacro baz [& body] `(do ~@body))
(declare qux)
[(defn in-vec [])]
(defn)")

(deftest forms
  (let [[tokens names] (corpus/scan-forms forms-source (fn [acc a b] (conj acc (subs forms-source a b))) [])]
    (testing "dropdel.py's tokens: comments dropped, strings kept, split at whitespace and , ( ) [ ] { } \" @ ^ ` ~"
      (is (= ["ns" "demo" "defn" ":private" "foo" "x" "str" "a" "b" "\\" "x" "def" ":doc" "d" "bar" "2" "defmacro" "baz"
              "&" "body" "do" "body" "declare" "qux" "defn" "in-vec" "defn"]
             tokens)))
    (testing "member-src.py's names, its quirks kept: a metadata map's tail is a name, `(defn)` defines `)`"
      (is (= ["foo" "\"d\"}" "baz" "in-vec" ")"] names)))))

(deftest string-index
  (let [ks (make-array 4)]
    (aset ks 0 "vs.core/a") (aset ks 1 "vs.core/b") (aset ks 2 "vs.core/a") (aset ks 3 "x")
    (let [ix (corpus/index ks 4)]
      (is (= 2 (corpus/find-str ix "vs.core/a")) "a key's last position")
      (is (= 1 (corpus/find-str ix "vs.core/b")))
      (is (= -1 (corpus/find-str ix "vs.core/c")))
      (is (= 3 (corpus/find-range ix "(x)" 1 2)))
      (is (= 3 (count (corpus/positions ix)))))
    (is (corpus/str< "vs.analyzer-scope/x" "vs.analyzer/y") "bytes: - before /")
    (is (not (corpus/str< "b" "ab")))))

(deftest literal-forms
  (is (= "'fx.core/adder'" (text/quote-str "fx.core/adder")))
  (is (= "\"it's\"" (text/quote-str "it's")))
  (is (= "b'\\x00asn\\x01\\x00\\x00\\x00'" (text/quote-bytes (fixture "modules/bad-magic.wasm"))))
  (is (= "[(3, 'a'), (4, 'b')]" (text/listing [(text/tuple ["3" (text/quote-str "a")]) (text/tuple ["4" (text/quote-str "b")])]))))

(deftest record-stream
  (let [st (stream/read-stream (fixture "oracle/merged/all.rec"))]
    (is (= 10 (:records st)))
    (is (= "" (stream/record-name st 0)) "the ns form's record")
    (is (= "fx.core/inc2" (stream/record-name st 1)))
    (is (= "fx.core/adder" (stream/record-name st 3)))
    (is (= "clo-b851fb5db20cd247" (stream/record-name st 4)))
    (is (stream/same-name? st 3 st 3))
    (is (not (stream/same-name? st 3 st 4)))
    (testing "the stream as a binary reads as its byte string does (one view)"
      (let [sb (stream/read-stream (fixture-bin "oracle/merged/all.rec"))]
        (is (= (:bytes st) (:bytes sb)))
        (is (= [10 "fx.core/adder" (vec (:leaf-at st)) (vec (:module-len st))]
               [(:records sb) (stream/record-name sb 3) (vec (:leaf-at sb)) (vec (:module-len sb))]))
        (is (stream/same-name? st 3 sb 3))))))

(deftest validator
  (testing "wasm-validate --enable-all's verdicts on the hand-built cases"
    (is (nil? (validate/check (fixture "modules/add.wasm"))))
    (is (nil? (validate/check (fixture "modules/empty.wasm"))))
    (doseq [f ["bad-export-index" "bad-local" "bad-magic" "bad-version" "stack-extra" "trailing-byte"
               "truncated-section" "type-mismatch" "unknown-opcode" "unknown-section"]]
      (is (string? (validate/check (fixture (str "modules/" f ".wasm")))) f)))
  (testing "wabt's own readings"
    (is (string? (validate/check (fixture "modules/probes/reffunc-undeclared.wasm"))) "ref.func needs an elem declaration")
    (is (string? (validate/check (fixture "modules/probes/rf-localset.wasm"))) "ref.func's (ref <type>) is not a funcref")
    (is (nil? (validate/check (fixture "modules/probes/rf-drop.wasm"))))
    (is (string? (validate/check (fixture "modules/probes/global-init-local.wasm"))) "an init reads imported globals only")
    (is (nil? (validate/check (fixture "modules/probes/meminit-nodc.wasm"))) "memory.init needs no data count")
    (is (string? (validate/check (fixture "modules/names/func-order.wasm"))) "name section: function indices increase"))
  (testing "a binary module gets its byte string's verdict"
    (is (nil? (validate/check (fixture-bin "modules/add.wasm"))))
    (doseq [f ["bad-magic" "type-mismatch" "unknown-opcode"]]
      (is (= (validate/check (fixture (str "modules/" f ".wasm"))) (validate/check (fixture-bin (str "modules/" f ".wasm")))) f))
    (is (string? (validate/check (binary))))))

(defn- fixture-path [f]
  (if (try (slurp (str "vs/toolchain/fixtures/linktools/" f)) true (catch Exception e false))
    (str "vs/toolchain/fixtures/linktools/" f)
    (str "toolchain/fixtures/linktools/" f)))

(deftest code-comparison
  (testing "streamdiff's mask: fx.vs against fx2.vs (one integer and one string changed) — code diffs at records 2 4 5 8 9"
    (let [a (stream/read-stream (fixture "oracle/merged/all.rec"))
          b (stream/read-stream (fixture "oracle/merged-b/all.rec"))
          same (fn [k] (code/same-code? (code/view (fixture-path (str "oracle/merged/m" k ".wasm")) a k)
                                        (code/view (fixture-path (str "oracle/merged-b/m" k ".wasm")) b k)))]
      (is (= [true true false true false false true true false false] (mapv same (range 10))))
      (is (code/same-code? nil nil) "no code against no code"))))
