(ns vs.tool.cc-wasm-kit
  "kit — clang ALREADY PRECOMPILED, for an install to fetch (cc-wasm-boot.c THE KIT; PIN.md \"The kit\").

     bin/vs compile toolchain/cc-wasm/kit.vs -o kit.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir \"$PWD::/\" kit.wasm <host> <module.wasm> <resource dir> <wasmtime-min> <out dir>

   from the tree's root (it starts wasmtime, tar, zstd, xz: vs.host's :proc, which `vs-aot --host` serves and `vs run` does
   not).

   <host>          linux-x86_64 | darwin-aarch64: the machine it is for. Any machine makes it: wasmtime compiles for a
                   target triple, and a named triple means that CPU family's baseline, never this machine's own features
   <module.wasm>   clang and lld for that CPU (pin.h CC_WASM_PIN_MOD, its sha256 the one pinned there)
   <resource dir>  clang's headers (the pinned resource.tar's resource/)
   <wasmtime-min>  that host's small runner, out of the pinned release's archive (toolchain/pins.tsv; 4 MB: it runs
                   precompiled modules and compiles none). A precompiled module runs on the exact version that made it: the
                   wasmtime on PATH does the compiling and is that version too
   <out dir>       gets clang-kit-<host>.tar.zst and .tar.xz (a stock Mac has no zstd; its tar reads xz), in parts when
                   one is over GitHub's 100 MiB

   Prints pin.h's lines for them. The archive holds the notices of what it is made of (licenses/ beside this file), and no
   date, owner or order of this machine's."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as host]))

(def targets {"linux-x86_64" "x86_64-unknown-linux-gnu" "darwin-aarch64" "aarch64-apple-darwin"})
(def PART "GitHub's file limit, with room" 94371840)

(defn- run! [argv & [opts]]
  (let [r (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null} opts))]
    (when-not (= 0 (:exit r)) (throw (ex-info (str (first argv) " failed (rc " (:exit r) "): " (:err r)) {:argv argv})))
    (str/trim (str (:out r)))))
(defn- first-word [s] (first (str/split s #"\s+")))
(defn- sha [p] (first-word (run! ["sha256sum" p])))
(defn- size [p] (parse-long (first-word (run! ["wc" "-c" p]))))
(defn- mb [n] (str (quot (+ n 500000) 1000000) " MB"))

(defn- parts!
  "the archive <stem>.tar.<ext>, split when it is over PART: how many files it is published as"
  [out stem ext]
  (let [f (str out "/" stem ".tar." ext) n (quot (+ (size f) (dec PART)) PART)]
    (when (> n 1)
      (run! ["split" "-b" (str PART) "-d" "-a" "1" "--numeric-suffixes=1" f (str out "/" stem ".")])
      (doseq [i (range 1 (inc n))]
        (run! ["mv" (str out "/" stem "." i) (str out "/" stem "-p" i "of" n ".tar." ext)])))
    n))

(defn- make! [host-name module resource wasmtime out]
  (let [target (or (targets host-name) (throw (ex-info (str "no such host: " host-name) {})))
        stem (str "clang-kit-" host-name)
        stage (str out "/" stem ".stage")
        tar (str out "/" stem ".tar")]
    (run! ["rm" "-rf" stage])
    (run! ["mkdir" "-p" (str stage "/bin")])
    (println (run! ["wasmtime" "--version"]) "compiles" (sha module) "for" target)
    ;; no address map, no unwind tables: a compiler's trap needs neither, and they are 138 of the 365 MB (MEASURED 2026-12-25).
    ;; Threads and concurrency off: wasmtime-min has neither, and clang uses neither.
    (run! ["wasmtime" "compile" "-W" "max-wasm-stack=8388608" "--target" target "-C" "native-unwind-info=n"
           "-D" "address-map=n" "-W" "concurrency-support=n,threads=n" module "-o" (str stage "/clang.cwasm")])
    (run! ["cp" "-L" wasmtime (str stage "/wasmtime")])
    (run! ["chmod" "755" (str stage "/wasmtime")])
    (run! ["cp" "-R" resource (str stage "/resource")])
    (run! ["cp" "-R" "toolchain/cc-wasm/licenses" (str stage "/licenses")])
    (doseq [l ["ld.lld" "ld64.lld" "lld-link" "wasm-ld"]] (run! ["touch" (str stage "/bin/" l)]))   ; clang -### asks only that they exist
    (run! ["tar" "--sort=name" "--mtime=@0" "--owner=0" "--group=0" "--numeric-owner" "-cf" tar "-C" stage "."])
    (println "unpacked" (mb (size tar)))
    (run! ["zstd" "-q" "-f" "-19" "--long=27" "-T0" tar "-o" (str tar ".zst")])
    (run! ["xz" "-k" "-f" "-9" "-T2" tar])
    (println (str "#define CC_WASM_KIT \"" stem "\""))
    (println (str "#define CC_WASM_KIT_OF \"" (sha module) "\""))
    (doseq [[ext n] [["zst" "ZST"] ["xz" "XZ"]]]
      (println (str "#define CC_WASM_KIT_" n "_SHA256 \"" (sha (str tar "." ext)) "\""))
      (println (str "#define CC_WASM_KIT_" n "_PARTS " (parts! out stem ext)))
      (println (str "#define CC_WASM_KIT_" n "_SIZE \"" (mb (size (str tar "." ext))) "\"")))
    (run! ["rm" "-rf" stage tar])))

(let [[h m r w o] *command-line-args*]
  (if o
    (make! h m r w o)
    (println "usage: kit.wasm, under vs-aot --host from the tree's root, <linux-x86_64|darwin-aarch64> <module.wasm> <resource dir> <wasmtime-min> <out dir>")))
