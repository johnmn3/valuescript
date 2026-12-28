(ns sister.seat-build
  "Builds a TeaVM sister seat: the Java classes a list names, compiled into one wasm module the VS process loads and
   calls in itself (seat/SisterSeat.java; the host's side is src/engine/aot/vs-bridge-java.h, the bridge's `java`
   family; the program's is src/vs/cohost/sister.vs). John, 2026-12-18: \"The teavm process is supposed to be embedded
   in the vs process.\" It replaces the bash seat.sh and the build.sh it called (deleted 2026-12-19; the pipeline runs
   no bash).

     vs-aot --host --inherit-env --dir /::/ seat-build.wasm <repo-root> <classes.txt> <out.wasm> [--members=<file>] [--at=<path>] [--native=<vs-aot>] [<jar or folder> …]

   prints `SEAT-SRC <out>.vs-src` (the VS namespace of each served class, GenSeat's: a source root a program requires them
   from) as soon as that folder stands whole, before the rest is begun: a compile needs no more. Then `SEAT <out.wasm>` and
   `SEAT ok`; exit 0, or 1 with a `SEAT FAIL <why>` line, or `SEAT KILLED <why>` when a signal ended one of its children
   (the machine ran out of memory, say): no fault of the classes. <out.wasm> gets its name when it is whole, so a folder without
   it is no seat, whenever its builder ended. --native: that engine makes the module's native code last (`SEAT-NATIVE ok`).

   THE STEPS, each a child the bridge's proc family runs:
     1  the pinned inputs (src/engine/endive-jit-teavm/test/fixtures/pins.txt, sha256-checked): TeaVM 0.14.1's jars
        (`jar tcp`) and wasi-sdk 27, fetched once into the cache, as fixtures.vs fetches them
     2  the classes, once per source change (a cache entry keyed by every source's sha): endive-jit-teavm's
        teavm-patches (tpatch, GC alone in tpatch-gc), the sister C backend's overlay (sister-patches' CTarget,
        ClassGenerator, StringPoolGenerator, the reflection intrinsics, wasi-port's C), this directory's patches
        (spatch: the bridge client, sockets, the event queue's turn, the C's try and frame headers) and driver (sister.Build, GenSeat, SyncMethods)
     3  GenSeat over the list on this JVM, by reflection over the jars: SeatDispatch.java and <out>.vs-src
     4  javac SisterSeat + SeatDispatch; TeaVM's C target (sister.Build) to all.c; wasi-sdk clang, four units at once, to
        <out.wasm>, exporting vs_seat_alloc, vs_seat_answer and vs_seat_out (c/vsbridge.h)
   A JDK class is served by TeaVM's classlib: list it as any class (GenSeat reads its members from this JVM). A line
   `? <class>` is served when it can be, and said when not (GenSeat's `SEAT-WITHOUT` lines). --members names a file of the
   member names the program spells, which bounds what else is served (GenSeat); --at the path the seat will stand at, which
   its namespaces open it by (without it VS_SISTER names it). `vs run` calls this for a program's own classes
   (src/vs/main/seat.vs).

   WHAT IS VS'S OWN STANDS IN THE PACK, <repo>/src/engine/aot/prebuilt/seat: the pinned jars, the classes of step 2 and the
   part of wasi-sdk the C needs, looked for there before the cache, so on a user's machine only the user's classes are
   compiled. `seat-build.wasm <repo-root> --parts=<folder>` makes them (`vs build --seat-pack`, toolchain/vs-build.vs).
   MEASURED before (2026-12-27, a two-file program's first launch): fetched and compiled there from 229,344 to 246,558 ms

     EJT_FIXTURE_CACHE   the cache (shared with fixtures.vs)   default $HOME/.cache/ejt-track-b
     EJT_M2              a Maven repository                    default $HOME/.m2/repository (read only)
     JAVA, JAVAC, CURL   default java, javac, curl on PATH"
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- env [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
(defn- now-ms [] (quot (System/nanoTime) 1000000))
(def args (vec *command-line-args*))
(def repo (nth args 0 (env "PWD" "/")))
(def here (s/join repo "src/engine/sister-c"))
(def ejt (s/join repo "src/engine/endive-jit-teavm"))
(def cache (env "EJT_FIXTURE_CACHE" (str (env "HOME" "/root") "/.cache/ejt-track-b")))
(def m2 (env "EJT_M2" (str (env "HOME" "/root") "/.m2/repository")))
(def java (env "JAVA" "java"))
(def javac (env "JAVAC" "javac"))
(def curl (env "CURL" "curl"))
;; the JVM's own options are not the build's: the session's proxy and trust store settings print on stderr
(def jvm-env {"JAVA_TOOL_OPTIONS" nil "_JAVA_OPTIONS" nil})

(def pack (s/join repo "src/engine/aot/prebuilt/seat"))
(def parts "the folder the pack's parts are made into, nil in any other run" (some (fn [a] (when (s/starts? a "--parts=") (subs a 8))) args))

(defn- fail [& xs] (throw (ex-info (apply str xs) {})))
(defn- ended "fail, of a child that ended as r says" [r & xs] (throw (ex-info (apply str xs) {:killed (some? (:signal r))})))
(defn- run [argv & [opts]] (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null :env jvm-env} opts)))
(defn- run! [what argv & [opts]]
  (let [r (run argv opts)]
    (when-not (= 0 (:exit r))
      (let [t (str (:err r) (:out r))]
        (ended r what " failed (rc " (:exit r) "): " (subs t (max 0 (- (count t) 3000))))))
    r))
(defn- file-sha [p] (when (s/exists? p) (first (str/split (str (:out (run! "sha256sum" ["sha256sum" p]))) #" "))))
(defn- key-of [parts] (subs (s/sha (str/join "\n" parts)) 0 16))

(def pins
  (vec (keep (fn [l] (let [t (str/trim l)]
                       (when (and (not= t "") (not (s/starts? t "#")))
                         (let [[kind nm sha ref] (str/split t #" ")] {:kind kind :name nm :sha sha :ref ref}))))
             (s/text-lines (slurp (s/join ejt "test/fixtures/pins.txt"))))))
(defn- pins-of [kind nm] (filter #(and (= kind (:kind %)) (= nm (:name %))) pins))

(defn- entry
  "the entry <name>-<key>: the pack's, or the cache's, made by (build! tmp) in a fresh tmp directory, then renamed into place"
  [nm k build!]
  (let [packed (s/join pack (str nm "-" k)) home (or parts cache) final (s/join home (str nm "-" k))]
    (if (and (nil? parts) (s/exists? packed))
      packed
      (do (when-not (s/exists? final)
            (let [t (s/join home (str "tmp-" nm "-" (now-ms)))]
              (s/mkdirs! t)
              (build! t)
              (s/rename! t final)))
          final))))

(defn- fetched
  "a file with sha256 `sha`: the pack's or `local` when it exists with that sha, else <cache>/dl/<sha> fetched from the first
   of `urls` that serves it, and checked: the sha decides what is taken, whoever served it"
  [sha urls local]
  (if-let [at (some (fn [p] (when (and p (s/exists? p) (= sha (file-sha p))) p)) [(when (nil? parts) (s/join pack (str "dl/" sha))) local])]
    at
    (let [dst (s/join cache (str "dl/" sha))]
      (when-not (and (s/exists? dst) (= sha (file-sha dst)))
        (s/mkdirs! (s/join cache "dl"))
        (let [part (str dst ".part-" (now-ms))]
          (loop [us urls why []]
            (if (empty? us)
              (fail (str/join "\n" why))
              (let [url (first us)
                    ;; a server that says to come back in hours (Maven Central's 429, MEASURED 2026-12-25: retry-after
                    ;; 20304) is not waited for: the next one is asked
                    r (run [curl "-sSLf" "--retry" "3" "--retry-max-time" "60" "-o" part url])
                    got (when (= 0 (:exit r)) (file-sha part))]
                (cond (= got sha) (s/rename! part dst)
                      (= 0 (:exit r)) (fail "fetched " url " has sha " got ", the pin is " sha)
                      :else (recur (rest us) (conj why (str "fetch " url " failed (rc " (:exit r) "): "
                                                            (str/trim (str (:err r))))))))))))
      dst)))

;; Google's public mirror of Maven Central, then Maven Central. MEASURED before (2026-12-25 7:15 AM ET): Central refused
;; this address for hours, and with no second source no seat could be built
(def maven-roots ["https://maven-central.storage-download.googleapis.com/maven2/" "https://repo1.maven.org/maven2/"])
(defn- jar [p] (fetched (:sha p) (map (fn [r] (str r (:ref p))) maven-roots) (s/join m2 (:ref p))))

(def wasi-parts
  "of wasi-sdk, what C for wasm32-wasip1 takes: the compiler, its linker and their two libraries, the compiler's headers and
   built-ins, and that target's C library. The archive whole is 422 MB, its other targets, C++ and tools most of it"
  ["VERSION" "bin/clang" "bin/clang-20" "bin/clang.cfg" "bin/lld" "bin/wasm-ld" "lib/libLLVM.so.20.1-wasi-sdk" "lib/libclang-cpp.so.20.1-wasi-sdk"
   "lib/clang/20/include" "lib/clang/20/lib/wasm32-unknown-wasip1" "share/wasi-sysroot/include/wasm32-wasip1" "share/wasi-sysroot/lib/wasm32-wasip1"])
(def wasi-left ["*/wasm32-wasip1/c++" "*/wasm32-wasip1/llvm-lto" "*/wasm32-wasip1/libc++*" "*/wasm32-wasip1/*.so"])

(defn- wasi-sdk []
  (let [p (first (pins-of "tarball" "wasi-sdk")) top "wasi-sdk-27.0-x86_64-linux"]
    (str (entry "wasi-sdk-c" (key-of (concat [(:sha p)] wasi-parts wasi-left))
                (fn [t] (run! "tar" (concat ["tar" "-xzf" (fetched (:sha p) [(:ref p)] nil) "-C" t] (map (fn [x] (str "--exclude=" x)) wasi-left)
                                            (map (fn [x] (str top "/" x)) wasi-parts)))))
         "/" top)))

(defn- java-files [d]
  (sort (mapcat (fn [n] (let [p (s/join d n)]
                          (cond (s/dir? p) (java-files p)
                                (str/ends-with? n ".java") [p]
                                :else [])))
                (s/list-dir d))))
(defn- c-files [d] (sort (map #(s/join d %) (filter #(or (str/ends-with? % ".c") (str/ends-with? % ".h")) (s/list-dir d)))))

(def sister-c (s/join repo "src/engine/sister-patches/fork/core/src/main/java/org/teavm/backend/c"))
(defn- sources []
  {"tpatch" (remove #(str/ends-with? % "/runtime/GC.java") (java-files (s/join ejt "teavm-patches")))
   "tpatch-gc" (filter #(str/ends-with? % "/runtime/GC.java") (java-files (s/join ejt "teavm-patches")))
   "overlay" (concat [(s/join sister-c "CTarget.java") (s/join sister-c "generate/ClassGenerator.java")
                      (s/join sister-c "generate/StringPoolGenerator.java")]
                     (java-files (s/join sister-c "intrinsic/reflection")))
   "spatch" (java-files (s/join here "patches"))
   "driver" (java-files (s/join here "driver"))})

(defn- classes
  "VS's own Java classes, for Java 17 whatever JDK compiles them: made once, they serve every later one"
  [tcp]
  (let [srcs (sources)
        port (concat (c-files (s/join ejt "wasi-port")) (c-files (s/join here "patches/core/org/teavm/backend/c")))
        names ["tpatch" "tpatch-gc" "overlay" "spatch" "driver"]
        k (key-of (concat ["--release 17"] (map :sha (pins-of "jar" "tcp"))
                          (map (fn [p] (str (subs p (count repo)) " " (file-sha p)))
                               (concat (mapcat #(get srcs %) names) port))))]
    (entry "seat-classes" k
           (fn [t]
             (doseq [nm names]
               (run! (str "javac " nm)
                     (concat [javac "--release" "17" "-nowarn" "-encoding" "UTF-8" "-d" (s/join t nm) "-cp" (str/join ":" tcp)]
                             (get srcs nm))))
             (let [od (s/join t "overlay/org/teavm/backend/c")]
               (s/mkdirs! od)
               (doseq [p port] (spit (s/join od (last (str/split p #"/"))) (slurp-bytes p))))))))

(def clang-flags ["--target=wasm32-wasip1" "-O2" "-w" "-iquote" "." "-D_WASI_EMULATED_MMAN" "-D_WASI_EMULATED_SIGNAL"
                  "-D_WASI_EMULATED_PROCESS_CLOCKS" "-mllvm" "-wasm-enable-sjlj" "-mllvm" "-wasm-use-legacy-eh=false"])
(def link-flags ["-lwasi-emulated-mman" "-lwasi-emulated-signal" "-lwasi-emulated-process-clocks" "-lsetjmp"
                 "-Wl,--stack-first" "-Wl,-z,stack-size=8388608" "-Wl,--max-memory=1073741824"
                 "-Wl,--export=vs_seat_alloc" "-Wl,--export=vs_seat_answer" "-Wl,--export=vs_seat_out"])

(defn- clang!
  "TeaVM's C to the module `out`: all.c's own includes dealt over four units compiled at once, then linked. MEASURED
   2026-12-25 (commons-io's IOUtils, FilenameUtils, IOConsumer and StringBuilderWriter whole, 4 cores): all.c as one unit
   187 s, the four 45 s"
  [clang c out]
  (let [lines (s/text-lines (slurp (s/join c "all.c")))
        file? (fn [l] (and (s/starts? l "#include \"") (str/ends-with? l ".c\"")))
        head (remove file? lines)
        files (vec (filter file? lines))
        kids (mapv (fn [i]
                     (spit (s/join c (str "unit" i ".c"))
                           (str (str/join "\n" (concat head (take-nth 4 (drop i files)))) "\n"))
                     (host/proc-spawn (concat [clang] clang-flags ["-c" (str "unit" i ".c") "-o" (str "unit" i ".o")])
                                      {:cwd c :in :null :out :null :err :capture :env jvm-env}))
                   (range 4))]
    (doseq [r (mapv host/proc-wait kids)]
      (when-not (= 0 (:exit r))
        (let [t (str (:err r))]
          (ended r "clang failed (rc " (:exit r) "): " (subs t 0 (min (count t) 3000))))))
    (run! "the seat's link" (concat [clang "--target=wasm32-wasip1"] (map (fn [i] (str "unit" i ".o")) (range 4))
                                    link-flags ["-o" out]) {:cwd c})))

(defn- seat-in! [w cls tcp sdk list out jars members at]
  (let [vsd (str (subs out 0 (- (count out) 5)) ".vs-src")
        cp (fn [& xs] (str/join ":" (flatten xs)))]
    (s/mkdirs! (s/join w "src"))
    (when (s/exists? vsd) (s/rm-tree! vsd))
    (s/mkdirs! vsd)
    (doseq [l (filter (fn [l] (s/starts? l "SEAT-WITHOUT")) (s/text-lines (:out
     (run! "GenSeat" [java "-cp" ;; this directory's class library first: a class only it has (java.util.concurrent.Executors,
                          ;; java.net.Socket) is TeaVM's too. MEASURED before (2026-12-25): "java.util.concurrent.Executors
                          ;; is not in TeaVM's class library"
                          (cp (map #(s/join cls %) ["driver" "spatch" "tpatch"]) tcp jars) "sister.GenSeat" list (s/join w "src/SeatDispatch.java") vsd
                          (or members (s/join w "members.none")) (or at "")]))))]
      (println l))
    (println (str "SEAT-SRC " vsd))
    ;; what a library finds by reflection (driver/sister/SeatReflection.java), TeaVM asking its services for it
    (s/mkdirs! (s/join w "app/META-INF/services"))
    (spit (s/join w "app/META-INF/services/org.teavm.classlib.ReflectionSupplier") "sister.SeatReflection\n")
    (spit (s/join w "src/SisterSeat.java") (slurp (s/join here "seat/SisterSeat.java")))
    (run! "javac the seat" [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join w "app") "-cp" (cp [(s/join cls "spatch")] tcp jars)
                            (s/join w "src/SisterSeat.java") (s/join w "src/SeatDispatch.java")])
    (run! "TeaVM C generation"
          ;; -Xss: TeaVM walks a method's blocks by recursion, and SeatDispatch's switch over the served classes nests one a
          ;; class. MEASURED before (2026-12-25, 554 of the JDK's classes served): StackOverflowError in OptimizingVisitor
          [java "-Xmx3g" "-Xss512m" (str "-Dsister.listed=" list) "-cp" (cp (map #(s/join cls %) ["overlay" "tpatch-gc" "spatch" "tpatch"]) tcp jars
                                   [(s/join cls "driver") (s/join w "app")])
           "sister.Build" "SisterSeat" (s/join w "c") "2"])
    (spit (s/join w "c/vsbridge.h") (slurp (s/join here "c/vsbridge.h")))
    (clang! (s/join sdk "bin/clang") (s/join w "c") (str out ".part"))
    (s/rename! (str out ".part") out)))

(defn- seat! "a seat, built in a work folder of its own, which goes whether the build ends well or not (54 MB for commons-io's)"
  [& args]
  (let [w (s/join cache (str "tmp-seat-" (now-ms)))]
    (try (apply seat-in! w args)
         (finally (s/rm-tree! w)))))

(defn- parts!
  "the pack's parts into the folder `parts`: dl/<sha> of each jar, the classes, and wasi-sdk's part"
  [tcp]
  (s/mkdirs! (s/join parts "dl"))
  (doseq [f tcp]
    (let [to (s/join parts (str "dl/" (file-sha f)))]
      (when-not (s/exists? to) (run! "cp" ["cp" f to]))))
  (println (str "SEAT-PARTS " (classes tcp) "\nSEAT-PARTS " (wasi-sdk)))
  0)

(defn- seat-main! []
  (when (< (count args) 3)
    (fail "usage: seat-build.wasm <repo-root> <classes.txt> <out.wasm> [<jar> …]"))
  (s/mkdirs! cache)
  (let [list (nth args 1) out (nth args 2)
        opt (fn [k] (some (fn [a] (when (s/starts? a k) (subs a (count k)))) (drop 3 args)))
        jars (vec (remove (fn [a] (s/starts? a "--")) (drop 3 args)))
        ;; jzlib is what TeaVM's java.util.zip is written over: a served class that inflates or deflates needs it. MEASURED
        ;; before (2026-12-25): "Class com.jcraft.jzlib.Inflater was not found", and no C was written
        tcp (mapv jar (concat (pins-of "jar" "tcp") (pins-of "jar" "jzlib")))
        cls (classes tcp)
        _ (seat! cls tcp (wasi-sdk) list out jars (opt "--members=") (opt "--at="))
        native (opt "--native=")
        made (when native (run [native "--build" out]))]
    (println (str "SEAT " out))
    (when made (println (if (= 0 (:exit made)) "SEAT-NATIVE ok" (str "SEAT-NATIVE " (:err made)))))
    (println "SEAT ok")
    0))

(defn main []
  (if parts
    (parts! (mapv jar (concat (pins-of "jar" "tcp") (pins-of "jar" "jzlib"))))
    (seat-main!)))

(let [code (try (main) (catch :default e (println (str (if (:killed (ex-data e)) "SEAT KILLED " "SEAT FAIL ") (ex-message e))) 1))]
  (when (not= code 0) (System/exit code)))
