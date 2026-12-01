(ns vs.tool.cc-wasm
  "cc-wasm <tool> [args...] — R8: the C compiler and linker that RUN AS WASM (clang and lld, one wasm32-wasip1
   multicall module, toolchain/cc-wasm/PIN.md), driven from ValueScript; no bash, no python.

   <tool>: cc | clang | clang++ (compile, and link through lld) or ld.lld | lld-link | ld64.lld | wasm-ld (the
   linker alone). The module runs on VS's runtime: the native object of the module when vs-aot has built it
   (`vs-aot --built`), else wasmtime (the fallback), with the host's / and the working directory preopened.

   A compile (-c, -S, -E, -M…) is one clang run (cc1 runs inside it). A link — clang cannot spawn a linker inside
   WASI — is two: `clang -### -fuse-ld=lld …` prints the linker's command line, then this driver runs that linker
   (the multicall module's ld.lld / lld-link / ld64.lld) on it.

   Defaults (each only when the caller did not say): --target=x86_64-unknown-linux-gnu; -resource-dir <the module's
   resource/>; for a *-linux-gnu target --sysroot=/ (the module was built with DEFAULT_SYSROOT=/usr, a WASI
   choice); for *-windows-gnu --sysroot=$VS_CC_WASM_MINGW (default /usr/x86_64-w64-mingw32 — mingw-w64's headers
   and CRT, redistributable); for *-apple-darwin -isysroot $SDKROOT (the user's own SDK: `xcrun --show-sdk-path`;
   no Apple file is shipped).

   Env: VS_CC_WASM the module (default $XDG_CACHE_HOME/vs/cc-wasm/llvm.wasm), VS_CC_WASM_RESOURCE (default
   <module's dir>/resource), VS_CC_WASM_ENGINE wasmtime|native|auto (default auto), WASMTIME (default wasmtime),
   VS_AOT (vs-aot, for the native path), VS_CC_WASM_VERBOSE=1 prints each run's argv on stderr."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as h]))

(defn- env [k d] (let [v (System/getenv k)] (if (and v (not= v "")) v d)))

(def ^:private home (env "HOME" "/"))
(def ^:private module (env "VS_CC_WASM" (str (env "XDG_CACHE_HOME" (str home "/.cache")) "/vs/cc-wasm/llvm.wasm")))
(def ^:private module-dir (let [i (str/last-index-of module "/")] (if i (subs module 0 i) ".")))
(def ^:private resource (env "VS_CC_WASM_RESOURCE" (str module-dir "/resource")))
(def ^:private verbose? (= "1" (env "VS_CC_WASM_VERBOSE" "0")))

(defn- has-prefix? [args p] (some #(str/starts-with? % p) args))

(defn- engine-argv
  "the argv that runs multicall `tool` of the module with `args` — natively when vs-aot has the module's object
   and the engine allows it, else on wasmtime"
  [tool args]
  (let [eng (env "VS_CC_WASM_ENGINE" "auto")
        aot (env "VS_AOT" "vs-aot")
        native? (and (not= eng "wasmtime")
                     (or (= eng "native")
                         (= 0 (:exit (h/proc-run [aot "--built" module] {:out :null :err :null})))))]
    (if native?
      (vec (concat [aot "--dir" "/::/" "--dir" ".::." "--inherit-env" module tool] args))
      (vec (concat [(env "WASMTIME" "wasmtime") "run" "-C" "cache=y" "-W" "max-wasm-stack=8388608"
                    "--dir" "/::/" "--dir" ".::." "--env" (str "PWD=" (env "PWD" "/"))
                    "--env" (str "TMPDIR=" (env "TMPDIR" "/tmp"))
                    "--argv0" tool module]
                   args)))))

(defn- run-tool
  "runs `tool` on `args`; opts as proc-run's. The proc-run map"
  [tool args opts]
  (let [argv (engine-argv tool args)]
    (when verbose? (binding [*out* *err*] (println (str "cc-wasm: " (str/join " " argv)))))
    (h/proc-run argv opts)))

(defn- target-of [args]
  (or (some #(when (str/starts-with? % "--target=") (subs % 9)) args)
      (let [i (.indexOf (vec args) "-target")] (when (>= i 0) (nth args (inc i) nil)))))

(defn- defaults
  "the caller's clang args with the driver's defaults added where the caller said nothing"
  [args]
  (let [t (or (target-of args) "x86_64-unknown-linux-gnu")
        sys? (or (has-prefix? args "--sysroot") (has-prefix? args "-isysroot"))
        sysroot (cond sys? []
                      (str/includes? t "linux") ["--sysroot=/"]
                      (str/includes? t "windows") [(str "--sysroot=" (env "VS_CC_WASM_MINGW" "/usr/x86_64-w64-mingw32"))]
                      (str/includes? t "darwin") (if-let [s (System/getenv "SDKROOT")] ["-isysroot" s] [])
                      :else [])]
    (vec (concat (when-not (target-of args) [(str "--target=" t)])
                 (when-not (has-prefix? args "-resource-dir") ["-resource-dir" resource])
                 sysroot
                 args))))

(def ^:private compile-only #{"-c" "-S" "-E" "-M" "-MM" "-fsyntax-only" "--version" "-v" "-###" "-print-targets"
                               "--help" "-dumpversion" "-dumpmachine"})

(defn- unquote-line
  "the args of one -### command line: double-quoted, backslash-escaped"
  [line]
  (loop [i 0 cur nil in? false acc []]
    (if (>= i (count line))
      (if cur (conj acc cur) acc)
      (let [c (subs line i (inc i))]
        (cond
          (and in? (= c "\\")) (recur (+ i 2) (str cur (subs line (inc i) (min (count line) (+ i 2)))) true acc)
          (= c "\"") (if in? (recur (inc i) cur false acc) (recur (inc i) (or cur "") true acc))
          (and (not in?) (= c " ")) (recur (inc i) nil false (if cur (conj acc cur) acc))
          :else (recur (inc i) (str cur c) in? acc))))))

(defn- linker-tool
  "the multicall name for the linker path clang printed"
  [path]
  (let [b (let [i (str/last-index-of path "/")] (if i (subs path (inc i)) path))]
    (cond (str/includes? b "lld-link") "lld-link"
          (str/includes? b "ld64") "ld64.lld"
          (str/includes? b "wasm-ld") "wasm-ld"
          :else "ld.lld")))

(defn- link
  "a link through lld: clang -### for the command lines, every one run here (a cc1 line too, for a .c given to a link)"
  [tool args]
  (let [r (run-tool tool (vec (concat ["-###" "-fuse-ld=lld"] args)) {:err :capture :out :capture})
        lines (->> (str/split-lines (str (:err r)))
                   (filter #(str/starts-with? (str/trim %) "\""))
                   (map #(unquote-line (str/trim %))))]
    (if (not= 0 (:exit r))
      (do (binding [*out* *err*] (print (:err r))) (:exit r))
      (loop [ls lines]
        (if (empty? ls)
          0
          (let [[exe & as] (first ls)
                t (if (some #{"-cc1" "-cc1as"} as) "clang" (linker-tool exe))
                e (:exit (run-tool t (vec as) {}))]
            (if (= 0 e) (recur (rest ls)) e)))))))

(defn run
  "cc-wasm <tool> [args...] -> exit code"
  [[tool & args]]
  (let [tool (if (= tool "cc") "clang" tool)
        args (vec args)]
    (cond
      (nil? tool) (do (println "usage: cc-wasm <cc|clang|clang++|ld.lld|lld-link|ld64.lld|wasm-ld> [args...]") 2)
      (#{"ld.lld" "lld-link" "ld64.lld" "wasm-ld"} tool) (:exit (run-tool tool args {}))
      (some compile-only args) (:exit (run-tool tool (defaults args) {}))
      :else (link tool (defaults args)))))

(System/exit (run (vec *command-line-args*)))
