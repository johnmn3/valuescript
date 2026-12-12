(ns vs.toolchain.invs-fixture
  "vs.toolchain.invs-fixture — W7-C PREP fixtures: the miniature jar's legs for the two-execution-point
   test (in-VS vs wasmtime). A tiny core-module writer and two wasi_snapshot_preview1 legs both points
   can run as they are:
     print-42  — _start computes 6*7, stores its decimal digits, fd_write(1, …) \"42\\n\"
     sockets   — the same body, but the module ALSO imports wasi_snapshot_preview1 sock_send, which
                 build-proof maps to wasi:sockets/tcp + wasi:sockets/udp: outside mini.core's caps.edn
   The jars are //src/mini:mini.core packed by vs.toolchain.build-jar/pack-jar (claude/bazel-w7-jar-caps)
   from the miniature lockfile; packing is deterministic, so a jar's sha256 is its identity."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.build-jar :as jar]))

(b/init-bytes!)

(defn- bs [ints] (b/bytes-of-ints ints))
(defn- nm [s] (b/join-bytes [(b/uleb (vs.core/byte-count s)) s]))
(defn- vec-of [items] (b/join-bytes (cons (b/uleb (count items)) items)))
(defn- sec [id content] (b/join-bytes [(bs [id]) (b/uleb (vs.core/byte-count content)) content]))

(defn module
  "a core module: {:types [[nparams nresults] …] (i32 only) :imports [[module name typeidx] …]
   :funcs [{:type t :locals n :code bytes} …] :memory pages-or-nil :exports [[name kind index] …]
   :data [[offset bytes] …]}"
  [{:keys [types imports funcs memory exports data]}]
  (let [ty (vec-of (mapv (fn [[np nr]] (bs (concat [0x60 np] (repeat np 0x7f) [nr] (repeat nr 0x7f)))) types))
        im (vec-of (mapv (fn [[mo n t]] (b/join-bytes [(nm mo) (nm n) (bs [0 t])])) imports))
        fs (vec-of (mapv (fn [f] (b/uleb (:type f))) funcs))
        me (when memory (vec-of [(bs [0 memory])]))
        ex (vec-of (mapv (fn [[n k i]] (b/join-bytes [(nm n) (bs [k]) (b/uleb i)])) exports))
        cd (vec-of (mapv (fn [f]
                           (let [body (b/join-bytes [(if (= 0 (:locals f)) (bs [0]) (bs [1 (:locals f) 0x7f]))
                                                     (:code f)])]
                             (b/join-bytes [(b/uleb (vs.core/byte-count body)) body])))
                         funcs))
        da (when (seq data)
             (vec-of (mapv (fn [[off d]] (b/join-bytes [(bs [0 0x41]) (b/sleb off) (bs [0x0b]) (nm d)])) data)))]
    (b/join-bytes (remove nil? [(bs [0 0x61 0x73 0x6d 1 0 0 0])
                                (sec 1 ty) (sec 2 im) (sec 3 fs)
                                (when me (sec 5 me))
                                (sec 7 ex) (sec 10 cd)
                                (when da (sec 11 da))]))))

(def ^:private print-42-code
  ;; mem[16] = '0' + (6*7)/10 ; mem[17] = '0' + (6*7)%10 ; fd_write(1, iovs=0, 1, nwritten=8) ; drop
  (bs [0x41 16 0x41 6 0x41 7 0x6c 0x22 0 0x41 10 0x6e 0x41 48 0x6a 0x3a 0 0
       0x41 17 0x20 0 0x41 10 0x70 0x41 48 0x6a 0x3a 0 0
       0x41 1 0x41 0 0x41 1 0x41 8 0x10 0 0x1a 0x0b]))

(def ^:private iovec-data
  [[0 (bs [16 0 0 0 3 0 0 0])] [18 (bs [10])]])

(def print-42-leg
  (module {:types [[4 1] [0 0]]
           :imports [["wasi_snapshot_preview1" "fd_write" 0]]
           :funcs [{:type 1 :locals 1 :code print-42-code}]
           :memory 1
           :exports [["memory" 2 0] ["_start" 0 1]]
           :data iovec-data}))

(def sockets-leg
  (module {:types [[4 1] [0 0] [5 1]]
           :imports [["wasi_snapshot_preview1" "fd_write" 0] ["wasi_snapshot_preview1" "sock_send" 2]]
           :funcs [{:type 1 :locals 1 :code print-42-code}]
           :memory 1
           :exports [["memory" 2 0] ["_start" 0 2]]
           :data iovec-data}))

(def label "//src/mini:mini.core")

(defn mini-jar
  "the miniature jar //src/mini:mini.core with one :vs leg, packed from lock (the miniature lockfile)"
  [lock leg-bytes]
  (jar/pack-jar lock label "mini.core" {:vs leg-bytes}))
