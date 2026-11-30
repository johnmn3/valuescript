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
  {;; the miniature's sister legs are all LIVE since 17:33 ET (W4-A :teavm, W4-B :lpy, W4-C :glojure/:jank), so the
   ;; :clj/:lpy stand-ins were removed; only the negative fixtures' modules are written here.
   ;; the shared-runtime negative fixture (John's ruling 2026-11-29 6:04 PM ET): python.wasm's import section, extracted —
   ;; the 42 wasi_snapshot_preview1 functions of the box rehearsal python.wasm (sha256 739110bc…, W4-B), in section
   ;; order (`build-proof --imports`), as a small module; its proof equals python.wasm's (14 interfaces)
   "test-fixtures/caps-drift/shared-runtime/python-imports.wasm"
   [["wasi_snapshot_preview1" "args_get"]
    ["wasi_snapshot_preview1" "args_sizes_get"]
    ["wasi_snapshot_preview1" "environ_get"]
    ["wasi_snapshot_preview1" "environ_sizes_get"]
    ["wasi_snapshot_preview1" "clock_res_get"]
    ["wasi_snapshot_preview1" "clock_time_get"]
    ["wasi_snapshot_preview1" "fd_advise"]
    ["wasi_snapshot_preview1" "fd_close"]
    ["wasi_snapshot_preview1" "fd_datasync"]
    ["wasi_snapshot_preview1" "fd_fdstat_get"]
    ["wasi_snapshot_preview1" "fd_fdstat_set_flags"]
    ["wasi_snapshot_preview1" "fd_filestat_get"]
    ["wasi_snapshot_preview1" "fd_filestat_set_size"]
    ["wasi_snapshot_preview1" "fd_filestat_set_times"]
    ["wasi_snapshot_preview1" "fd_pread"]
    ["wasi_snapshot_preview1" "fd_prestat_get"]
    ["wasi_snapshot_preview1" "fd_prestat_dir_name"]
    ["wasi_snapshot_preview1" "fd_pwrite"]
    ["wasi_snapshot_preview1" "fd_read"]
    ["wasi_snapshot_preview1" "fd_readdir"]
    ["wasi_snapshot_preview1" "fd_seek"]
    ["wasi_snapshot_preview1" "fd_sync"]
    ["wasi_snapshot_preview1" "fd_tell"]
    ["wasi_snapshot_preview1" "fd_write"]
    ["wasi_snapshot_preview1" "path_create_directory"]
    ["wasi_snapshot_preview1" "path_filestat_get"]
    ["wasi_snapshot_preview1" "path_filestat_set_times"]
    ["wasi_snapshot_preview1" "path_link"]
    ["wasi_snapshot_preview1" "path_open"]
    ["wasi_snapshot_preview1" "path_readlink"]
    ["wasi_snapshot_preview1" "path_remove_directory"]
    ["wasi_snapshot_preview1" "path_rename"]
    ["wasi_snapshot_preview1" "path_symlink"]
    ["wasi_snapshot_preview1" "path_unlink_file"]
    ["wasi_snapshot_preview1" "poll_oneoff"]
    ["wasi_snapshot_preview1" "proc_exit"]
    ["wasi_snapshot_preview1" "sched_yield"]
    ["wasi_snapshot_preview1" "random_get"]
    ["wasi_snapshot_preview1" "sock_accept"]
    ["wasi_snapshot_preview1" "sock_recv"]
    ["wasi_snapshot_preview1" "sock_send"]
    ["wasi_snapshot_preview1" "sock_shutdown"]]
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
