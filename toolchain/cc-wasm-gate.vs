(ns vs.tool.cc-wasm-gate
  "cc-wasm-gate <step> <tree1> <work> — R8's gate, run on the native host (vs-aot --host --inherit-env --dir /::/), every
   compile and link by clang.wasm + lld.wasm through the compiled driver ($VS_CC_WASM_DRIVER, on $VS_CC_WASM_HOST):
     linux    <tree1>: the cc-wasm launcher, aot/build.c, then build.c's engine executables with CC = the launcher, then
              <tree1>'s vs -e \"(+ 1 2 3)\" with a fresh VS_AOT_CACHE (<work>/cache-wasm) so the front's native object
              comes from clang.wasm too; PASS when it prints 6
     windows  <tree1> = a tree with the win32 port (release/r4-windows): vs-load.exe, vs-aot.exe, vs.exe for
              x86_64-w64-windows-gnu against mingw-w64 ($VS_CC_WASM_MINGW, $VS_CC_WASM_LIBGCC)
     darwin   <tree1>: vs, vs-aot, vs-load for arm64-apple-macos11 against $VS_CC_WASM_DARWIN (darwin-sysroot.cmake)
   Each step prints one line a product: path, bytes, wall ms; and exits non-zero at the first failure. No bash, no python."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as h]))

(defn- env [k d] (let [v (System/getenv k)] (if (and v (not= v "")) v d)))
(def ^:private host (env "VS_CC_WASM_HOST" "vs-aot"))
(def ^:private driver (env "VS_CC_WASM_DRIVER" "cc-wasm.wasm"))

(defn- size-of [p]
  (let [r (wasi/path-filestat p)]
    (if (number? r) -1 (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt r (+ 32 j)))))))))

(defn- sh!
  "runs argv (opts as proc-run's); its wall ms. Throws on a non-zero exit"
  [what argv opts]
  (let [t0 (System/currentTimeMillis)
        r (h/proc-run (vec argv) opts)
        dt (- (System/currentTimeMillis) t0)]
    (when (not= 0 (:exit r))
      (throw (ex-info (str what ": exit " (:exit r) " " (str (:err r))) {:argv argv})))
    dt))

(defn- cc! [what args] (sh! what (concat [host "--host" "--inherit-env" "--dir" "/::/" driver "clang"] args) {}))

(defn- product [p ms] (println (str/join "\t" [p (size-of p) ms])))

(defn- linux [t w]
  (let [a (str t "/spike/chicory-selfhost/aot")
        bin (str w "/bin")
        launcher (str bin "/cc-wasm")]
    (sh! "mkdir" ["mkdir" "-p" bin (str a "/out")] {})
    (product launcher (cc! "launcher" ["-O2" (str "-DCC_WASM_DRIVER=\"" driver "\"") (str t "/toolchain/cc-wasm/cc-wasm.c")
                                       "-o" launcher]))
    (product (str a "/out/build") (cc! "build.c" ["-O2" "-o" (str a "/out/build") (str a "/build.c")]))
    (let [ms (sh! "aot/build" [(str a "/out/build")] {:env {"CC" launcher}})]
      (doseq [x ["vs" "vs-aot" "vs-load" "vs-term" "vs-interp" "vs-embed-native" "vs-boot"]]
        (product (str a "/out/" x) ms)))
    (let [t0 (System/currentTimeMillis)
          r (h/proc-run [(str a "/out/vs") "-e" "(+ 1 2 3)"]
                        {:env {"CC" launcher "VS_AOT_CACHE" (str w "/cache-wasm")} :out :capture})
          dt (- (System/currentTimeMillis) t0)
          out (str/trim (str (:out r)))]
      (println (str/join "\t" ["vs -e (+ 1 2 3)" (pr-str out) (:exit r) dt]))
      (if (and (= 0 (:exit r)) (= out "6")) (do (println "GATE-LINUX: PASS") 0) (do (println "GATE-LINUX: FAIL") 1)))))

(defn- windows [t w]
  (let [a (str t "/spike/chicory-selfhost/aot")
        o (str w "/windows")
        c ["--target=x86_64-w64-windows-gnu" "-O2" (str "-I" a) (str "-I" a "/win32") "-include" "vs_platform.h"]
        l [(str a "/win32/vs_platform_win32.c") (str "-L" (env "VS_CC_WASM_LIBGCC" "/usr/lib/gcc/x86_64-w64-mingw32/14-posix"))
           "-Wl,--export-all-symbols" "-static" "-lws2_32" "-lbcrypt" "-lpthread" "-lm"]
        def-aot "-DVS_AOT_DIR=\"C:/vs/spike/chicory-selfhost/aot\""]
    (sh! "mkdir" ["mkdir" "-p" o] {})
    (product (str o "/vs-load.exe") (cc! "vs-load.exe" (concat c ["-o" (str o "/vs-load.exe") (str a "/vs-load.c")] l)))
    (product (str o "/vs-aot.exe") (cc! "vs-aot.exe" (concat c [def-aot "-o" (str o "/vs-aot.exe") (str a "/vs-aot.c")] l)))
    (product (str o "/vs.exe") (cc! "vs.exe" (concat c [def-aot "-DVS_ROOT=\"C:/vs\"" "-o" (str o "/vs.exe") (str a "/vs.c")] l)))
    0))

(defn- darwin [t w]
  (let [a (str t "/spike/chicory-selfhost/aot")
        o (str w "/darwin")
        c ["--target=arm64-apple-macos11" "-isysroot" (env "VS_CC_WASM_DARWIN" "darwin-sysroot") "-O2" (str "-I" a)
           "-DVS_AOT_DIR=\"/usr/local/lib/vs/aot\"" "-DVS_ROOT=\"/usr/local/lib/vs\""]
        l ["-lm" "-lpthread" "-ldl" "-lsqlite3"]]
    (sh! "mkdir" ["mkdir" "-p" o] {})
    (doseq [x ["vs" "vs-aot" "vs-load"]]
      (product (str o "/" x) (cc! x (concat c ["-o" (str o "/" x) (str a "/" x ".c")] l (when (= x "vs-load") ["-rdynamic"])))))
    0))

(defn run [[step t w]]
  (try
    (case step
      "linux" (linux t w)
      "windows" (windows t w)
      "darwin" (darwin t w)
      (do (println "usage: cc-wasm-gate linux|windows|darwin <tree> <work>") 2))
    (catch Exception e (println (str "GATE " step ": FAIL " (ex-message e))) 1)))

(System/exit (run (vec *command-line-args*)))
