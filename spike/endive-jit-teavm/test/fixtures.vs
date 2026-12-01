(ns ejt.track-b-fixtures
  "Track B's test fixtures, built from pinned sources into a content-addressed cache (DESIGN §7.12):

     vs-aot --host --inherit-env --dir /::/ fixtures.wasm <repo-root>

   prints one `FIXTURE <name> <path>` line per input of track_b_test.vs, then `FIXTURES ok`; exit 0, or 1 with a
   `FIXTURES FAIL <why>` line. Every input comes from this tree or from test/fixtures/pins.txt, sha256-checked:
     jars       TeaVM 0.14.1 (tcp), endive 1.2.0 + ASM (ecp), jzlib: $EJT_M2/<ref> when its sha is the pin's, else
                fetched from Maven Central into the cache and checked
     wasi-sdk   the pinned wasi-sdk 27 release tarball, fetched, checked, unpacked
     prog, mini the two programs, test/fixtures/*.wasm.gz (their unit numbers are these bytes' functions)
     classes    javac of this tree: slice/ (MethodSlice), endive/ (SliceEquiv, Dump), driver/ (Build), teavm-patches/
                (tpatch; GC.java alone in tpatch-gc), the chicory spike's sister C-backend classes + wasi-port/*.c|h
                (overlay)
     rt         endive's runtime jar, unpacked
     gen-prog, gen-mini   endive's generated classes of each program (ejt.endive.Dump, one function a class)
     slice      the slice module: TeaVM C generation of ejt.slice.MethodSlice + wasi-sdk clang -O2 (the 4..8 MiB
                default build), checked against the slice pin
   Each product lives at <cache>/<name>-<key>, the key a sha256 over everything it is made from (source bytes,
   pins, the toolchain's version line, flags); it is built in a fresh <cache>/tmp-… directory and renamed into place,
   so a present entry is complete. Nothing outside the cache is written.
     EJT_FIXTURE_CACHE   the cache            default $HOME/.cache/ejt-track-b
     EJT_M2              a Maven repository   default $HOME/.m2/repository (read only)
     JAVA, JAVAC, CURL   default java, javac, curl on PATH"
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- env [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
(defn- now-ms [] (quot (System/nanoTime) 1000000))
(def repo (or (first *command-line-args*) (env "PWD" "/")))
(def ejt (s/join repo "spike/endive-jit-teavm"))
(def cache (env "EJT_FIXTURE_CACHE" (str (env "HOME" "/root") "/.cache/ejt-track-b")))
(def m2 (env "EJT_M2" (str (env "HOME" "/root") "/.m2/repository")))
(def java (env "JAVA" "java"))
(def javac (env "JAVAC" "javac"))
(def curl (env "CURL" "curl"))

(defn- fail [& xs] (throw (ex-info (apply str xs) {})))
(defn- run [argv & [opts]] (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null} opts)))
(defn- run! [what argv & [opts]]
  (let [r (run argv opts)]
    (when-not (= 0 (:exit r))
      (fail what " failed (rc " (:exit r) "): " (subs (str (:err r) (:out r)) 0 (min 2000 (count (str (:err r) (:out r)))))))
    r))
(defn- file-sha [p] (when (s/exists? p) (first (str/split (str (:out (run! "sha256sum" ["sha256sum" p]))) #" "))))
(defn- key-of [parts] (subs (s/sha (str/join "\n" parts)) 0 16))

(def pins
  (vec (keep (fn [l] (let [t (str/trim l)]
                       (when (and (not= t "") (not (s/starts? t "#")))
                         (let [[kind nm sha ref] (str/split t #" ")] {:kind kind :name nm :sha sha :ref ref}))))
             (s/text-lines (slurp (s/join ejt "test/fixtures/pins.txt"))))))
(defn- pins-of [kind nm] (filter #(and (= kind (:kind %)) (= nm (:name %))) pins))
(defn- pin [kind nm] (or (first (pins-of kind nm)) (fail "no pin " kind " " nm)))

(defn- tmp-dir [nm] (let [d (s/join cache (str "tmp-" nm "-" (now-ms)))] (s/mkdirs! d) d))
(defn- entry
  "the cache entry <name>-<key>: made by (build! tmp) in a fresh tmp directory, then renamed into place"
  [nm k build!]
  (let [final (s/join cache (str nm "-" k))]
    (when-not (s/exists? final)
      (let [t (tmp-dir nm)]
        (build! t)
        (s/rename! t final)))
    final))

;; ── pinned downloads ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- fetched
  "a file with sha256 `sha`: `local` when it exists with that sha, else <cache>/dl/<sha> fetched from url and checked"
  [sha url local]
  (if (and local (s/exists? local) (= sha (file-sha local)))
    local
    (let [dst (s/join cache (str "dl/" sha))]
      (when-not (and (s/exists? dst) (= sha (file-sha dst)))
        (s/mkdirs! (s/join cache "dl"))
        (let [part (str dst ".part-" (now-ms))]
          (run! (str "fetch " url) [curl "-sSLf" "--retry" "3" "-o" part url])
          (let [got (file-sha part)]
            (when-not (= got sha) (fail "fetched " url " has sha " got ", the pin is " sha)))
          (s/rename! part dst)))
      dst)))

(defn- jar [p] (fetched (:sha p) (str "https://repo1.maven.org/maven2/" (:ref p)) (s/join m2 (:ref p))))
(defn- jars [nm] (mapv jar (pins-of "jar" nm)))
(defn- pin-shas [nm] (mapv :sha (pins-of "jar" nm)))

(defn- wasi-sdk []
  (let [p (pin "tarball" "wasi-sdk")]
    (str (entry "wasi-sdk" (subs (:sha p) 0 16)
                (fn [t] (run! "tar" ["tar" "-xzf" (fetched (:sha p) (:ref p) nil) "-C" t])))
         "/wasi-sdk-27.0-x86_64-linux")))

(defn- program [nm]
  (let [p (pin "program" nm)
        d (entry (str "program-" nm) (subs (:sha p) 0 16)
                 (fn [t] (let [gz (s/join t (str nm ".wasm.gz"))]
                           (spit gz (slurp-bytes (s/join ejt (str "test/fixtures/" (:ref p)))))
                           (run! "gzip" ["gzip" "-d" "-f" gz])
                           (let [got (file-sha (s/join t (str nm ".wasm")))]
                             (when-not (= got (:sha p)) (fail nm ".wasm has sha " got ", the pin is " (:sha p)))))))]
    (s/join d (str nm ".wasm"))))

;; ── this tree's classes ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- java-files
  "the .java files under directory d, recursively, sorted"
  [d]
  (sort (mapcat (fn [n] (let [p (s/join d n)]
                          (cond (s/dir? p) (java-files p)
                                (str/ends-with? n ".java") [p]
                                :else [])))
                (s/list-dir d))))
(defn- c-files [d] (sort (map #(s/join d %) (filter #(or (str/ends-with? % ".c") (str/ends-with? % ".h")) (s/list-dir d)))))

(def sister (s/join repo "spike/chicory-selfhost/sister-patches/fork/core/src/main/java/org/teavm/backend/c"))
(defn- sources []
  {"slice" (java-files (s/join ejt "slice/ejt/slice"))
   "eq" (java-files (s/join ejt "endive"))
   "driver" (java-files (s/join ejt "driver"))
   "tpatch" (remove #(str/ends-with? % "/runtime/GC.java") (java-files (s/join ejt "teavm-patches")))
   "tpatch-gc" (filter #(str/ends-with? % "/runtime/GC.java") (java-files (s/join ejt "teavm-patches")))
   "overlay" (concat [(s/join sister "CTarget.java") (s/join sister "generate/ClassGenerator.java")
                      (s/join sister "generate/StringPoolGenerator.java")]
                     (java-files (s/join sister "intrinsic/reflection")))})

(defn- version-line [argv] (let [r (run argv)] (str/trim (first (s/text-lines (str (:err r) (:out r)))))))

(defn- classes [tcp ecp]
  (let [srcs (sources)
        port (c-files (s/join ejt "wasi-port"))
        k (key-of (concat [(version-line [javac "-version"])] (pin-shas "tcp") (pin-shas "ecp")
                          (map (fn [p] (str (subs p (count repo)) " " (file-sha p)))
                               (concat (mapcat #(get srcs %) ["slice" "eq" "driver" "tpatch" "tpatch-gc" "overlay"]) port))))
        cp (fn [& xs] (str/join ":" (flatten xs)))]
    (entry "classes" k
           (fn [t]
             (let [jc (fn [nm extra] (run! (str "javac " nm)
                                           (concat [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join t nm) "-cp" (cp extra tcp)]
                                                   (get srcs nm))))]
               (jc "slice" []) (jc "driver" []) (jc "tpatch" []) (jc "tpatch-gc" []) (jc "overlay" [])
               (jc "eq" [(s/join t "slice") ecp])
               (let [od (s/join t "overlay/org/teavm/backend/c")]
                 (s/mkdirs! od)
                 (doseq [p port] (spit (s/join od (last (str/split p #"/"))) (slurp-bytes p)))))))))

(defn- rt [ecp-jars]
  (let [rj (or (first (filter #(str/includes? (:ref %) "run/endive/runtime/") (pins-of "jar" "ecp"))) (fail "no runtime jar pin"))]
    (entry "rt" (subs (:sha rj) 0 16) (fn [t] (run! "unzip" ["unzip" "-q" "-o" (jar rj) "-d" t])))))

(defn- gen [nm prog cls tcp ecp]
  (entry (str "gen-" nm) (key-of [(file-sha prog) cls (version-line [java "-version"])])
         (fn [t] (run! (str "Dump " nm)
                       [java "-cp" (str/join ":" (concat [(s/join cls "eq") (s/join cls "slice")] tcp ecp))
                        "ejt.endive.Dump" prog t "1"]))))

;; the 4..8 MiB default build (DESIGN §7.9): C generation, then one translation unit through wasi-sdk 27
(def clang-flags ["--target=wasm32-wasip1" "-O2" "-w" "-D_WASI_EMULATED_MMAN" "-D_WASI_EMULATED_SIGNAL"
                  "-D_WASI_EMULATED_PROCESS_CLOCKS" "-mllvm" "-wasm-enable-sjlj" "-mllvm" "-wasm-use-legacy-eh=false"
                  "all.c" "-lwasi-emulated-mman" "-lwasi-emulated-signal" "-lwasi-emulated-process-clocks" "-lsetjmp"
                  "-Wl,--stack-first" "-Wl,-z,stack-size=8388608" "-Wl,--max-memory=134217728" "-o" "slice.wasm"])

(defn- slice [cls tcp jz sdk]
  (let [p (pin "slice" "slice")
        k (key-of (concat [cls (version-line [java "-version"]) (slurp (s/join sdk "VERSION"))]
                          (pin-shas "jzlib") clang-flags))
        d (entry "slice" k
                 (fn [t]
                   (let [c (s/join t "c")]
                     (run! "C generation"
                           [java "-Xmx3g" "-cp" (str/join ":" (concat [(s/join cls "overlay") (s/join cls "tpatch-gc")
                                                                     (s/join cls "tpatch")] tcp jz
                                                                    [(s/join cls "driver") (s/join cls "slice")]))
                            "ejt.Build" "ejt.slice.MethodSlice" c "c" "2"])
                     (run! "clang" (concat [(s/join sdk "bin/clang")] clang-flags) {:cwd c})
                     (s/rename! (s/join c "slice.wasm") (s/join t "slice.wasm"))
                     (s/rm-tree! c))))
        w (s/join d "slice.wasm")
        got (file-sha w)]
    (when-not (= got (:sha p))
      (fail "slice.wasm built from this tree has sha " got ", the pin is " (:sha p)
            " (sources changed: rebuild, re-run the tests, then update the slice pin)"))
    w))


;; ── the no-JDK compiler (nojdk_test.vs): endive's compiler, patched to need no reflection or class loading, built
;; by TeaVM's C target into wasm32 (endive-compile.wasm), and ejt-link built into wasm (ejt-link.wasm) ───────────────

(defn- ecp-no-compiler [_] (mapv jar (remove #(str/ends-with? (:ref %) "/compiler-1.2.0.jar") (pins-of "jar" "ecp"))))

(defn- nojdk-classes
  "endive 1.2.0's compiler sources (the pinned Maven sources jar) + endive-patch/0001..0010 (git apply), javac'd, and
   this tree's nojdk/ classes (EndiveCompile, GenMethodTable, CBuild, NoJdkPipeline) -> <entry>/{comp,nj}"
  [ecp]
  (let [src (jar (pin "jar" "endive-src"))
        pdir (s/join ejt "endive-patch")
        patches (sort (map #(s/join pdir %) (filter #(str/ends-with? % ".patch") (s/list-dir pdir))))
        nj-src (java-files (s/join ejt "nojdk"))
        k (key-of (concat [(version-line [javac "-version"]) (file-sha src)] (pin-shas "ecp")
                          (map (fn [p] (str (subs p (count repo)) " " (file-sha p))) (concat patches nj-src))))]
    (entry "nojdk" k
           (fn [t]
             (let [sd (s/join t "src") cp (str/join ":" (ecp-no-compiler ecp))]
               (s/mkdirs! sd)
               (run! "unzip endive sources" ["unzip" "-q" "-o" src "-d" sd])
               (doseq [p patches] (run! (str "git apply " p) ["git" "apply" "-p5" p] {:cwd sd}))
               (run! "javac endive compiler"
                     (concat [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join t "comp") "-cp" cp]
                             (remove #(str/ends-with? % "/module-info.java") (java-files (s/join sd "run")))))
               (run! "javac nojdk" (concat [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join t "nj") "-cp"
                                            (str (s/join t "comp") ":" cp)] nj-src))
               (s/rm-tree! sd))))))

(def c-jobs (env "EJT_JOBS" "2"))

(defn- endive-compile
  "TeaVM C generation of ejt.nojdk.EndiveCompile (96 MiB heap) + CBuild: one wasi-sdk compile a file of TeaVM's
   all.txt (Validator.c at -Os: its validateFunction is past wasmtime's function-size limit at -O2), then the link;
   checked against the endive-compile pin"
  [cls nj tcp jz ecp sdk]
  (let [p (pin "nojdk" "endive-compile")
        k (key-of (concat [cls nj (version-line [java "-version"]) (slurp (s/join sdk "VERSION"))] (pin-shas "jzlib")))
        d (entry "endive-compile" k
                 (fn [t]
                   (let [c (s/join t "c") o (s/join t "obj")]
                     (run! "C generation"
                           [java "-Xmx3g" "-Dejt.maxHeapMiB=96" "-cp"
                            (str/join ":" (concat [(s/join cls "overlay") (s/join cls "tpatch-gc") (s/join cls "tpatch")]
                                                  tcp jz [(s/join cls "driver") (s/join nj "nj") (s/join nj "comp")]
                                                  (ecp-no-compiler ecp)))
                            "ejt.Build" "ejt.nojdk.EndiveCompile" c "c" "2"])
                     (s/mkdirs! o)
                     (run! "CBuild" [java "-cp" (s/join nj "nj") "ejt.nojdk.CBuild" c sdk o (s/join t "endive-compile.wasm")
                                     c-jobs "--os" "classes/run/endive/wasm/Validator.c"])
                     (s/rm-tree! c) (s/rm-tree! o))))
        w (s/join d "endive-compile.wasm")
        got (file-sha w)]
    (when-not (= got (:sha p))
      (fail "endive-compile.wasm built from this tree has sha " got ", the pin is " (:sha p)
            " (sources changed: rebuild, re-run nojdk_test, then update the endive-compile pin)"))
    w))

(defn- ejt-link-wasm [sdk]
  (let [src (s/join ejt "link/ejt-link.c")
        d (entry "ejt-link-wasm" (key-of [(file-sha src) (slurp (s/join sdk "VERSION"))])
                 (fn [t] (run! "clang ejt-link" [(s/join sdk "bin/clang") "--target=wasm32-wasip1" "-O2" "-o"
                                                 (s/join t "ejt-link.wasm") src])))]
    (s/join d "ejt-link.wasm")))
(defn main []
  (s/mkdirs! cache)
  (let [tcp (jars "tcp") ecp (jars "ecp") jz (jars "jzlib")
        cls (classes tcp ecp)
        prog (program "prog") mini (program "mini")
        r (rt ecp)
        out [["slice" (slice cls tcp jz (wasi-sdk))]
             ["gen-prog" (gen "prog" prog cls tcp ecp)] ["gen-mini" (gen "mini" mini cls tcp ecp)]
             ["rt" r] ["prog" prog] ["mini" mini]
             ["slice-cp" (str/join ":" (concat [(s/join cls "slice")] tcp))]
             ["equiv-cp" (str/join ":" (concat [(s/join cls "eq") (s/join cls "slice")] tcp ecp))]]
        ;; `fixtures.wasm <repo-root> nojdk` adds nojdk_test.vs's inputs (the no-JDK compiler, ejt-link.wasm)
        out (if (= "nojdk" (second *command-line-args*))
              (let [nj (nojdk-classes ecp) sdk (wasi-sdk)]
                (concat out [["endive-compile" (endive-compile cls nj tcp jz ecp sdk)]
                             ["shaded" (s/join nj "comp/run/endive/compiler/internal/Shaded.class")]
                             ["nojdk-cp" (str/join ":" (concat [(s/join nj "nj") (s/join nj "comp")] (ecp-no-compiler ecp)))]
                             ["ejt-link-wasm" (ejt-link-wasm sdk)] ["wasi-sdk" sdk]
                             ["runtime-jar" (jar (first (filter #(str/ends-with? (:ref %) "/runtime-1.2.0.jar") (pins-of "jar" "ecp"))))]
                             ["wasm-jar" (jar (first (filter #(str/ends-with? (:ref %) "/wasm-1.2.0.jar") (pins-of "jar" "ecp"))))]]))
              out)]
    (doseq [[n p] out] (println (str "FIXTURE " n " " p)))
    (println "FIXTURES ok")
    0))

(let [code (try (main) (catch :default e (println (str "FIXTURES FAIL " (ex-message e))) 1))]
  (when (not= code 0) (System/exit code)))
