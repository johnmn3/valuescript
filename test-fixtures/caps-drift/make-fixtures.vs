(ns make-caps-fixtures
  "W4-D fixture generator (Bazel build-out IMPL-PLAN §4.1, §4.2): writes the wasm modules the drift/budget
   fixtures and the miniature's FIXTURE-STATED sister legs are proven over. Run from the tree root:
     bin/vs run test-fixtures/caps-drift/make-fixtures.vs
   · test-fixtures/caps-drift/doctored-build/doctored.wasm — toolchain/fixtures/hello.wasm with ONE extra import spliced
     into its import section (wasi:http/outgoing-handler@0.2.0 · handle), the rest byte-identical: the
     doctored module of negative gate (a).
   · stand-in leg modules: a minimal valid module (one func type, imports only) whose import section is the
     leg's crossing surface as stated in the fixture (no sister compiler output is in the base). Their
     proof runs on the real Layer-2 reader; their sets are FIXTURE-STATED, named so in every report.
   Output is byte-deterministic: running it twice writes identical files."
  {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]))

(b/init-bytes!)

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- u-str [v] (b/bytes-of-ints v))

(defn- name-bytes [s] (b/join-bytes [(u-str (wasm/enc-u (count s))) s]))

(defn- import-entry [[module name]]
  (b/join-bytes [(name-bytes module) (name-bytes name) (b/byte-str 0) (b/byte-str 0)]))

(defn- section [id content]
  (b/join-bytes [(b/byte-str id) (u-str (wasm/enc-u (count content))) content]))

(defn module-with-imports
  "a minimal valid module: type section [func () -> ()], import section = imports (each a func of type 0)"
  [imports]
  (b/join-bytes [(u-str [0 97 115 109 1 0 0 0])
                 (section 1 (u-str [1 96 0 0]))
                 (section 2 (b/join-bytes (into [(u-str (wasm/enc-u (count imports)))]
                                                (map import-entry imports))))]))

(defn splice-import
  "the module s with one more func import appended to its import section (the build_proof suite's splice)"
  [s module name]
  (let [m (wasm/parse s)
        sec (first (filter (fn [x] (= 2 (first x))) (:sections m)))
        cstart (nth sec 1) cend (nth sec 2) hdr (nth sec 3)
        cnt (wasm/uleb s cstart)
        content (b/join-bytes [(u-str (wasm/enc-u (+ cnt 1))) (subs s (wasm/leb-end s cstart) cend)
                               (import-entry [module name])])]
    (b/join-bytes [(subs s 0 hdr) (b/byte-str 2) (u-str (wasm/enc-u (count content))) content
                   (subs s cend)])))

(defn- write! [rel s]
  (let [p (str pwd "/" rel)
        e (wasi/path-write p s 0)]
    (when-not (= e 0) (throw (ex-info (str "cannot write " p " (errno " e ")") {})))
    (println (str "wrote " rel " (" (count s) " bytes)"))))

(def stand-ins
  "rel path -> the stand-in leg's imports (FIXTURE-STATED crossing surfaces)"
  {;; the miniature's sister legs (test-fixtures/build/mini): java/mini/TimeFiles.java (java.time +
   ;; java.nio.file), py/mini_paths.py (pathlib + time), go/minihttp/minihttp.go (net/http handler),
   ;; and a jank leg held to its declared set
   "test-fixtures/build/mini/legs/mini.core.clj.wasm"
   [["wasi:clocks/wall-clock@0.2.0" "now"]
    ["wasi:filesystem/preopens@0.2.0" "get-directories"]
    ["wasi:filesystem/types@0.2.0" "[method]descriptor.open-at"]
    ["wasi:io/streams@0.2.0" "[method]output-stream.blocking-write-and-flush"]]
   "test-fixtures/build/mini/legs/mini.core.lpy.wasm"
   [["wasi:clocks/wall-clock@0.2.0" "now"]
    ["wasi:filesystem/preopens@0.2.0" "get-directories"]
    ["wasi:filesystem/types@0.2.0" "[method]descriptor.open-at"]
    ["wasi:io/streams@0.2.0" "[method]input-stream.blocking-read"]]
   "test-fixtures/build/mini/legs/mini.core.glj.wasm"
   [["wasi:http/types@0.2.0" "[method]outgoing-response.body"]
    ["wasi:io/streams@0.2.0" "[method]output-stream.blocking-write-and-flush"]]
   "test-fixtures/build/mini/legs/mini.core.jank.wasm"
   [["wasi:cli/stdout@0.2.0" "get-stdout"]
    ["wasi:io/streams@0.2.0" "[method]output-stream.blocking-write-and-flush"]]
   ;; negative gate (c): a program whose proven set widens past its declared budget
   "test-fixtures/caps-drift/program-lock/prog.wasm"
   [["wasi:cli/stdout@0.2.0" "get-stdout"]
    ["wasi:sockets/tcp@0.2.0" "[method]tcp-socket.start-connect"]]
   ;; negative gate (b): the budget-violating library's module (never read: analysis refuses first)
   "test-fixtures/caps-drift/budget-lib/lib.wasm"
   [["wasi:cli/stdout@0.2.0" "get-stdout"]
    ["wasi:sockets/tcp@0.2.0" "[method]tcp-socket.start-connect"]]})

(doseq [[rel imports] (sort-by key stand-ins)]
  (write! rel (module-with-imports imports)))

(write! "test-fixtures/caps-drift/doctored-build/doctored.wasm"
        (splice-import (let [r (wasi/path-read (str pwd "/toolchain/fixtures/hello.wasm"))] (if (number? r) (throw (ex-info "cannot read hello.wasm" {})) r))
                       "wasi:http/outgoing-handler@0.2.0" "handle"))
