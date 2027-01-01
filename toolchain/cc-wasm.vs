(ns vs.tool.cc-wasm
  "cc-wasm <tool> [args...] — R8: the C compiler and linker that RUN AS WASM (clang and lld, one wasm32-wasip1
   multicall module, toolchain/cc-wasm/PIN.md), driven from ValueScript; no bash, no python.

   <tool>: cc | clang | clang++ (compile, and link through lld) or ld.lld | lld-link | ld64.lld | wasm-ld (the
   linker alone; give it absolute paths). The module runs on VS's runtime: the native object of the module when vs-aot has built it
   (`vs-aot --built`), else wasmtime (the fallback), with the host's / preopened and clang's -working-directory set to
   $PWD (a second preopen of "." breaks absolute outputs: MEASURED 2026-11-30, "unable to open output file").

   A compile (-c, -S, -E, -M…) is one clang run (cc1 runs inside it). A link — clang can neither spawn a linker nor
   make a temporary inside WASI — compiles each source it was given to an object beside the output, then
   `clang -### -fuse-ld=lld …` on the objects prints the linker's command line, and this driver runs that linker
   (the multicall module's ld.lld / lld-link / ld64.lld) on it.

   Defaults (each only when the caller did not say): --target=<the host's> (x86_64|aarch64-unknown-linux-gnu,
   arm64|x86_64-apple-macos11, x86_64-w64-windows-gnu; VS_CC_WASM_TARGET overrides); -resource-dir <the module's
   resource/>; for a *-linux-gnu target --sysroot=/ (the module was built with DEFAULT_SYSROOT=/usr, a WASI
   choice); for *-windows-gnu --sysroot=$VS_CC_WASM_MINGW (default /usr/x86_64-w64-mingw32 — mingw-w64's headers
   and CRT, redistributable); for *-apple-* -isysroot $SDKROOT, else `xcrun --show-sdk-path` (the user's own SDK;
   no Apple file is shipped).

   Env: VS_CC_WASM the module (default $XDG_CACHE_HOME/vs/cc-wasm/llvm-<x86_64|aarch64>.wasm by the host's CPU —
   X86;WebAssembly or AArch64;WebAssembly, PIN.md — else llvm.wasm there), VS_CC_WASM_RESOURCE (default
   <module's dir>/resource), VS_CC_WASM_ENGINE wasmtime|native|auto (default auto), WASMTIME (default wasmtime),
   VS_AOT (vs-aot, for the native path), VS_CC_WASM_VERBOSE=1 prints each run's argv on stderr."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as h]))

(defn- env [k d] (let [v (System/getenv k)] (if (and v (not= v "")) v d)))

(def ^:private home (env "HOME" "/"))
(defn- host-arch
  "x86_64 | aarch64 | nil: the host's CPU, which picks the module (one native backend per module, PIN.md)"
  []
  (let [w (System/getenv "PROCESSOR_ARCHITECTURE")
        m (or (when (and w (not= w "")) w)
              (try (let [r (h/proc-run ["uname" "-m"] {:out :capture :err :null})]
                     (when (= 0 (:exit r)) (str/trim (str (:out r)))))
                   (catch Exception _ nil)))]
    (case (str/lower-case (str m))
      ("x86_64" "amd64") "x86_64"
      ("arm64" "aarch64") "aarch64"
      nil)))

(def ^:private module
  (or (let [v (System/getenv "VS_CC_WASM")] (when (and v (not= v "")) v))
      (let [d (str (env "XDG_CACHE_HOME" (str home "/.cache")) "/vs/cc-wasm/")
            a (host-arch)
            m (when a (str d "llvm-" a ".wasm"))]
        (if (and m (not (number? (wasi/path-filestat m)))) m (str d "llvm.wasm")))))
(def ^:private module-dir (let [i (str/last-index-of module "/")] (if i (subs module 0 i) ".")))
(def ^:private resource (env "VS_CC_WASM_RESOURCE" (str module-dir "/resource")))
(def ^:private verbose? (= "1" (env "VS_CC_WASM_VERBOSE" "0")))

(defn- has-prefix? [args p] (some #(str/starts-with? % p) args))

(defn- hostcall-fuel
  "the option by which wasmtime lets the linker read an object and write a library of over 128 MB, as argv; [] where this
   wasmtime does not know it (cc-wasm-boot.c A LIBRARY OVER 128 MB)"
  [wasmtime]
  (if (str/includes? (str (:out (h/proc-run [wasmtime "run" "-S" "help"] {:in :null :out :capture :err :null}))) "hostcall-fuel=")
    ["-S" "hostcall-fuel=4294967296"]
    []))

(defn- engine-argv
  "the argv that runs multicall `tool` of the module with `args` — natively when vs-aot has the module's object
   and the engine allows it, else on wasmtime"
  [tool args]
  (let [eng (env "VS_CC_WASM_ENGINE" "auto")
        aot (env "VS_AOT" "vs-aot")
        native? (and (not= eng "wasmtime")
                     (or (= eng "native")
                         (try (= 0 (:exit (h/proc-run [aot "--built" module] {:out :null :err :null})))
                              (catch Exception _ false))))]
    (if native?
      (vec (concat [aot "--dir" "/::/" "--inherit-env" module tool] args))
      (vec (concat [(env "WASMTIME" "wasmtime") "run" "-C" "cache=y"]
                   (if (= tool "clang") [] (hostcall-fuel (env "WASMTIME" "wasmtime")))
                   ["-W" "max-wasm-stack=8388608"
                    "--dir" "/::/" "--env" (str "PWD=" (env "PWD" "/"))
                    "--env" (str "TMPDIR=" (env "TMPDIR" "/tmp"))
                    "--argv0" tool module]
                   args)))))

(defn- run-tool
  "runs `tool` on `args`; opts as proc-run's. The proc-run map"
  [tool args opts]
  (let [argv (engine-argv tool args)]
    (when verbose? (binding [*out* *err*] (println (str "cc-wasm: " (str/join " " argv)))))
    (h/proc-run argv opts)))

(defn- pos-of
  "the index of the first x in xs, else -1 (no .indexOf on a vector: MEASURED 2026-12-01 02:50 ET, the driver's
   `--version` trapped RUN-TRIP form 293 indexOf)"
  [xs x]
  (loop [i 0 s (seq xs)] (cond (nil? s) -1 (= (first s) x) i :else (recur (inc i) (next s)))))

(defn- target-of [args]
  (or (some #(when (str/starts-with? % "--target=") (subs % 9)) args)
      (let [i (pos-of args "-target")] (when (>= i 0) (nth args (inc i) nil)))))

(defn- sh-out [argv]
  (try (let [r (h/proc-run argv {:out :capture :err :null})] (when (= 0 (:exit r)) (str/trim (str (:out r)))))
       (catch Exception _ nil)))

(defn- host-triple
  "the target when the caller names none: the host's own (VS_CC_WASM_TARGET overrides) — so the same build.c, run with
   CC = the launcher, makes a Linux ELF on Linux, a Mach-O on a Mac and a PE on Windows"
  []
  (or (let [v (System/getenv "VS_CC_WASM_TARGET")] (when (and v (not= v "")) v))
      (let [a (or (host-arch) "x86_64")
            os (if (= "Windows_NT" (System/getenv "OS")) "Windows" (or (sh-out ["uname" "-s"]) "Linux"))]
        (cond (= os "Darwin") (str (if (= a "aarch64") "arm64" a) "-apple-macos11")
              (= os "Windows") (str a "-w64-windows-gnu")
              :else (str a "-unknown-linux-gnu")))))

(defn- defaults
  "the caller's clang args with the driver's defaults added where the caller said nothing"
  [args]
  (let [t (or (target-of args) (host-triple))
        sys? (or (has-prefix? args "--sysroot") (has-prefix? args "-isysroot"))
        sysroot (cond sys? []
                      (str/includes? t "linux") ["--sysroot=/"]
                      (str/includes? t "windows") [(str "--sysroot=" (env "VS_CC_WASM_MINGW" "/usr/x86_64-w64-mingw32"))]
                      (or (str/includes? t "darwin") (str/includes? t "apple"))
                      (if-let [s (or (let [v (System/getenv "SDKROOT")] (when (and v (not= v "")) v))
                                     (sh-out ["xcrun" "--show-sdk-path"]))]
                        ["-isysroot" s] [])
                      :else [])]
    (vec (concat ["-working-directory" (env "PWD" "/")]
                 (when-not (target-of args) [(str "--target=" t)])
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

(def ^:private source-exts [".c" ".cc" ".cpp" ".cxx" ".s" ".S" ".m"])

(defn- source? [a] (and (not (str/starts-with? a "-")) (some #(str/ends-with? a %) source-exts)))

(defn- split-sources
  "[sources other-args output]: the args' source files, the rest with -o and its operand taken out, the -o path"
  [args]
  (loop [as args srcs [] flags [] out nil]
    (if (empty? as)
      [srcs flags out]
      (let [a (first as)]
        (cond (= a "-o") (recur (drop 2 as) srcs flags (second as))
              (and (str/starts-with? a "-o") (> (count a) 2)) (recur (next as) srcs flags (subs a 2))
              (source? a) (recur (next as) (conj srcs a) flags out)
              :else (recur (next as) srcs (conj flags a) out))))))

(defn- link-lines
  "clang -### for a link of objects only (no source, so the driver makes no temporary): its command lines. -B
   <module dir>/bin/: clang resolves -fuse-ld=lld by finding ld.lld / ld64.lld / lld-link on its program path, and
   the module has no directory of its own and the host none on PATH (MEASURED 2026-12-01 04:31 ET: \"invalid linker
   name in argument '-fuse-ld=lld'\"); build-llvm-wasm puts those names in out/bin/ as links to the module"
  [tool args]
  (let [r (run-tool tool (vec (concat ["-###" "-fuse-ld=lld" "-B" (str module-dir "/bin/")] args)) {:err :capture :out :capture})]
    (if (not= 0 (:exit r))
      (do (binding [*out* *err*] (print (:err r))) (:exit r))
      (->> (str/split-lines (str (:err r)))
           (filter #(str/starts-with? (str/trim %) "\""))
           (map #(unquote-line (str/trim %)))
           vec))))

(defn- link
  "a link through lld. Clang cannot spawn inside WASI and cannot make a temporary there, so: each source given to the
   link is compiled here to <output>.cc-wasm.<i>.o (removed after), clang -### prints the link's command line for the
   objects, and this driver runs that linker (the multicall module's ld.lld / lld-link / ld64.lld) itself"
  [tool args]
  (let [[srcs flags out] (split-sources args)
        out (or out "a.out")
        base (if (str/starts-with? out "/") out (str (env "PWD" ".") "/" out))
        objs (vec (map-indexed (fn [i _] (str base ".cc-wasm." i ".o")) srcs))
        cleanup (fn [] (doseq [o objs] (wasi/path-unlink-file o)))
        ce (loop [i 0]
             (if (>= i (count srcs))
               0
               (let [e (:exit (run-tool tool (vec (concat flags ["-Wno-unused-command-line-argument" "-c" (nth srcs i)
                                                                 "-o" (nth objs i)]))
                                        {}))]
                 (if (= 0 e) (recur (inc i)) e))))]
    (if (not= 0 ce)
      (do (cleanup) ce)
      (let [lines (link-lines tool (vec (concat flags objs ["-o" base])))
            e (if (number? lines)
                lines
                (loop [ls lines]
                  (if (empty? ls)
                    0
                    (let [[exe & as] (first ls)
                          t (if (some #{"-cc1" "-cc1as"} as) "clang" (linker-tool exe))
                          e (:exit (run-tool t (vec as) {}))]
                      (if (= 0 e) (recur (rest ls)) e)))))]
        (cleanup)
        (when (= 0 e)   ;; WASI has no mode bits: lld writes 0666, so the host marks the link's output executable
          (try (h/proc-run ["chmod" "+x" base] {:out :null :err :null}) (catch Exception _ nil)))
        e))))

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
