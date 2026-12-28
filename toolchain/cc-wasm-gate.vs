(ns vs.tool.cc-wasm-gate
  "cc-wasm-gate <step> <tree1> <work> — R8's gate, run on the native host (vs-aot --host --inherit-env --dir /::/), every
   compile and link by clang.wasm + lld.wasm through the compiled driver ($VS_CC_WASM_DRIVER, on $VS_CC_WASM_HOST):
     linux    <tree1>: the cc-wasm launcher, aot/build.c, then build.c's engine executables with CC = the launcher, then
              <tree1>'s vs -e \"(+ 1 2 3)\" with a fresh VS_AOT_CACHE (<work>/cache-wasm) so the front's native object
              comes from clang.wasm too; PASS when it prints 6
     windows  <tree1> = a tree with the win32 port (release/r4-windows): vs-load.exe, vs-aot.exe, vs.exe for
              x86_64-w64-windows-gnu against mingw-w64 ($VS_CC_WASM_MINGW, $VS_CC_WASM_LIBGCC)
     line     <tree1>: cc-wasm-boot and toolchain/cc-wasm/test/cc-wasm-long-link.c, both by the native CC, then a link of 3,000
              objects whose line is over 1 MB; needs no engine, front or driver of the tree
     (no darwin step: Mach-O builds run only on a Mac, against its own SDK — John 2026-12-01 3:11 AM ET)
   Each step first builds the driver's native object with a NATIVE CC ($VS_CC_WASM_NATIVE_CC, default cc) into the
   host cache ($VS_CC_WASM_HOST_CACHE, default <work>/cache-host), so nothing under it calls the launcher as the host's
   CC (the 2026-12-01 fork bomb); the linux step prints the -v include search list of one compile.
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

(def ^:private native-cc (env "VS_CC_WASM_NATIVE_CC" "cc"))

(defn- host-cache [w] (env "VS_CC_WASM_HOST_CACHE" (str w "/cache-host")))

(defn- host-env
  "the env the host vs-aot runs the driver with: a NATIVE CC for the driver's own native object (never the launcher:
   CC = the launcher on a cold cache recursed without end, MEASURED 2026-12-01 00:37 ET), the host cache. The
   launcher hands the host the same CC (VS_CC_WASM_NATIVE_CC), so its runs hit the object warmed here (the cache key
   carries the compiler: MEASURED 02:50 ET, CC unset after a gcc warm recompiled all 668 files)"
  [w]
  {"CC" native-cc "VS_AOT_CACHE" (host-cache w) "VS_ENGINE_CC" nil "VS_CC_WASM_ACTIVE" nil})

(defn- warm!
  "builds the driver's native object in the host cache with the native CC, once, before anything runs through it"
  [w]
  (println (str/join "\t" ["driver native object (" native-cc ")" (host-cache w)
                           (sh! "warm the driver" [host "--build" driver] {:env (host-env w) :out :null})])))

(defn- cc! [w what args] (sh! what (concat [host "--host" "--inherit-env" "--dir" "/::/" driver "clang"] args) {:env (host-env w)}))

(defn- pos-of
  "the index of the first x in xs, else -1 (no .indexOf on a vector: MEASURED 2026-12-01 02:50 ET, the driver's
   `--version` trapped RUN-TRIP form 293 indexOf)"
  [xs x]
  (loop [i 0 s (seq xs)] (cond (nil? s) -1 (= (first s) x) i :else (recur (inc i) (next s)))))

(defn- include-list!
  "one compile with -v: the include search list clang.wasm used, printed line by line"
  [w args]
  (let [r (h/proc-run (vec (concat [host "--host" "--inherit-env" "--dir" "/::/" driver "clang" "-v" "-fsyntax-only"] args))
                      {:env (host-env w) :err :capture :out :null})
        ls (str/split-lines (str (:err r)))
        from (pos-of ls "#include <...> search starts here:")
        to (pos-of ls "End of search list.")]
    (when (or (not= 0 (:exit r)) (< from 0) (< to from))
      (throw (ex-info (str "include list: exit " (:exit r) " " (:err r)) {})))
    (doseq [l (subvec (vec ls) (inc from) to)] (println (str "include\t" (str/trim l))))))

(defn- product [p ms] (println (str/join "\t" [p (size-of p) ms])))

(defn- linux [t w]
  (let [a (str t "/src/engine/aot")
        bin (str w "/bin")
        launcher (str bin "/cc-wasm")]
    (sh! "mkdir" ["mkdir" "-p" bin (str a "/out")] {})
    (warm! w)
    (include-list! w ["-O2" (str "-I" a) (str a "/vs-load.c")])
    (product launcher (cc! w "launcher" ["-O2" (str "-DCC_WASM_DRIVER=\"" driver "\"") (str t "/toolchain/cc-wasm/cc-wasm.c")
                                       "-o" launcher]))
    (product (str a "/out/build") (cc! w "build.c" ["-O2" "-o" (str a "/out/build") (str a "/build.c")]))
    (let [ms (sh! "aot/build" [(str a "/out/build")] {:env {"CC" launcher "VS_ENGINE_CC" nil "VS_CC_WASM_HOST_CACHE" (host-cache w)
                                                                "VS_CC_WASM_NATIVE_CC" native-cc "VS_CC_WASM_ACTIVE" nil}})]
      (doseq [x ["vs" "vs-aot" "vs-load" "vs-term" "vs-interp" "vs-embed-native" "vs-boot"]]
        (product (str a "/out/" x) ms)))
    (let [t0 (System/currentTimeMillis)
          r (h/proc-run [(str a "/out/vs") "-e" "(+ 1 2 3)"]
                        ;; NO CC: vs-aot's default compiler is the cc-wasm launcher build.c put beside it (John
                        ;; 4:33 AM ET), and with VS_CC_WASM unset and a fresh XDG_CACHE_HOME the launcher fetches the
                        ;; module by digest (pin.h) on this first run
                        {:env {"CC" nil "VS_HOST_CC" nil "VS_ENGINE_CC" nil "VS_AOT_CACHE" (str w "/cache-wasm")
                               "VS_CC_WASM" nil "XDG_CACHE_HOME" (str w "/xdg")
                               "VS_CC_WASM_HOST_CACHE" (host-cache w) "VS_CC_WASM_NATIVE_CC" native-cc
                               "VS_CC_WASM_ACTIVE" nil}
                         :out :capture})
          dt (- (System/currentTimeMillis) t0)
          out (str/trim (str (:out r)))]
      (println (str/join "\t" ["vs -e (+ 1 2 3)" (pr-str out) (:exit r) dt]))
      (if (and (= 0 (:exit r)) (= out "6")) (do (println "GATE-LINUX: PASS") 0) (do (println "GATE-LINUX: FAIL") 1)))))

(defn- windows [t w]
  (let [a (str t "/src/engine/aot")
        o (str w "/windows")
        c ["--target=x86_64-w64-windows-gnu" "-O2" (str "-I" a) (str "-I" a "/win32") "-include" "vs_platform.h"]
        l [(str a "/win32/vs_platform_win32.c") (str "-L" (env "VS_CC_WASM_LIBGCC" "/usr/lib/gcc/x86_64-w64-mingw32/14-posix"))
           "-Wl,--export-all-symbols" "-static" "-lws2_32" "-lbcrypt" "-lpthread" "-lm"]
        def-aot "-DVS_AOT_DIR=\"C:/vs/src/engine/aot\""]
    (sh! "mkdir" ["mkdir" "-p" o] {})
    (warm! w)
    (product (str o "/vs-load.exe") (cc! w "vs-load.exe" (concat c ["-o" (str o "/vs-load.exe") (str a "/vs-load.c")] l)))
    (product (str o "/vs-aot.exe") (cc! w "vs-aot.exe" (concat c [def-aot "-o" (str o "/vs-aot.exe") (str a "/vs-aot.c")] l)))
    ;; vs.exe as the windows-gate workflow builds it: the warm -e's mesh in-process (win32/vs_inproc_mesh.c, -lwinmm),
    ;; the interpreter's adapters (<aot>/out/vs-interp-adapters.h — the linux step, or aot/build, writes it) and JNI's
    ;; headers ($VS_CC_WASM_JDK, default /usr/lib/jvm/default-java; MEASURED 05:08 ET: without the mesh source,
    ;; "undefined symbol: vs_inproc_mesh")
    (let [jdk (env "VS_CC_WASM_JDK" "/usr/lib/jvm/default-java")]
      (product (str o "/vs.exe")
               (cc! w "vs.exe" (concat c [(str "-I" a "/out") (str "-I" jdk "/include") (str "-I" jdk "/include/linux")
                                          def-aot "-DVSEN_AOT_DIR=\"C:/vs/src/engine/aot\"" "-DVS_ROOT=\"C:/vs\""
                                          "-Wno-unused-function" "-o" (str o "/vs.exe") (str a "/vs.c")
                                          (str a "/win32/vs_inproc_mesh.c")]
                                       l ["-lwinmm"]))))
    0))

(defn- line [t w]
  (let [c (str t "/toolchain/cc-wasm") boot (str w "/cc-wasm-boot") test (str w "/cc-wasm-long-link") d (str w "/line-" (System/currentTimeMillis))]
    (sh! "mkdir" ["mkdir" "-p" d] {})
    (product boot (sh! "cc-wasm-boot" [native-cc "-O1" (str "-I" c) "-o" boot (str c "/cc-wasm-boot.c")] {}))
    (product test (sh! "cc-wasm-long-link" [native-cc "-O1" "-o" test (str c "/test/cc-wasm-long-link.c")] {}))
    (println (str/join "\t" ["link of 3000 objects" (sh! "the long link" [test boot d] {})]))
    (sh! "rm" ["rm" "-r" d] {})
    (println "GATE-LINE: PASS")
    0))

(defn run [[step t w]]
  (try
    (case step
      "linux" (linux t w)
      "host" (linux t w)   ;; the same step on any host: the driver's default target is the host's (a Mac: Mach-O)
      "windows" (windows t w)
      "line" (line t w)
      (do (println "usage: cc-wasm-gate linux|host|windows|line <tree> <work> (Mach-O builds run only on a Mac)") 2))
    (catch Exception e (println (str "GATE " step ": FAIL " (ex-message e))) 1)))

(System/exit (run (vec *command-line-args*)))
