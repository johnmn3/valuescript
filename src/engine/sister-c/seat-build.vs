(ns sister.seat-build
  "Builds a TeaVM sister seat: the Java classes a list names, compiled into one wasm module the VS process loads and
   calls in itself (seat/SisterSeat.java; the host's side is src/engine/aot/vs-bridge-java.h, the bridge's `java`
   family; the program's is src/vs/cohost/sister.vs). John, 2026-12-18: \"The teavm process is supposed to be embedded
   in the vs process.\" It replaces the bash seat.sh and the build.sh it called (deleted 2026-12-19; the pipeline runs
   no bash).

     vs-aot --host --inherit-env --dir /::/ seat-build.wasm <repo-root> <classes.txt> <out.wasm> [--members=<file>] [--at=<path>] [<jar or folder> …]

   prints `SEAT <out.wasm>` and `SEAT-SRC <out>.vs-src` (the VS namespace of each served class, GenSeat's: a source
   root a program requires them from), then `SEAT ok`; exit 0, or 1 with a `SEAT FAIL <why>` line.

   THE STEPS, each a child the bridge's proc family runs:
     1  the pinned inputs (src/engine/endive-jit-teavm/test/fixtures/pins.txt, sha256-checked): TeaVM 0.14.1's jars
        (`jar tcp`) and wasi-sdk 27, fetched once into the cache, as fixtures.vs fetches them
     2  the classes, once per source change (a cache entry keyed by every source's sha): endive-jit-teavm's
        teavm-patches (tpatch, GC alone in tpatch-gc), the sister C backend's overlay (sister-patches' CTarget,
        ClassGenerator, StringPoolGenerator, the reflection intrinsics, wasi-port's C), this directory's patches
        (spatch: the bridge client, sockets, the event queue's turn) and driver (sister.Build, GenSeat, SyncMethods)
     3  GenSeat over the list on this JVM, by reflection over the jars: SeatDispatch.java and <out>.vs-src
     4  javac SisterSeat + SeatDispatch; TeaVM's C target (sister.Build) to all.c; wasi-sdk clang to <out.wasm>,
        exporting vs_seat_alloc, vs_seat_answer and vs_seat_out (c/vsbridge.h)
   A JDK class is served by TeaVM's classlib: list it as any class (GenSeat reads its members from this JVM). A line
   `? <class>` is served when it can be, and said when not (GenSeat's `SEAT-WITHOUT` lines). --members names a file of the
   member names the program spells, which bounds what else is served (GenSeat); --at the path the seat will stand at, which
   its namespaces open it by (without it VS_SISTER names it). `vs run` calls this for a program's own classes
   (src/vs/main/seat.vs).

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

(defn- fail [& xs] (throw (ex-info (apply str xs) {})))
(defn- run [argv & [opts]] (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null :env jvm-env} opts)))
(defn- run! [what argv & [opts]]
  (let [r (run argv opts)]
    (when-not (= 0 (:exit r))
      (let [t (str (:err r) (:out r))]
        (fail what " failed (rc " (:exit r) "): " (subs t (max 0 (- (count t) 3000))))))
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
  "the cache entry <name>-<key>: made by (build! tmp) in a fresh tmp directory, then renamed into place"
  [nm k build!]
  (let [final (s/join cache (str nm "-" k))]
    (when-not (s/exists? final)
      (let [t (s/join cache (str "tmp-" nm "-" (now-ms)))]
        (s/mkdirs! t)
        (build! t)
        (s/rename! t final)))
    final))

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

(defn- wasi-sdk []
  (let [p (first (pins-of "tarball" "wasi-sdk"))]
    (str (entry "wasi-sdk" (subs (:sha p) 0 16)
                (fn [t] (run! "tar" ["tar" "-xzf" (fetched (:sha p) (:ref p) nil) "-C" t])))
         "/wasi-sdk-27.0-x86_64-linux")))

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

(defn- version-line [argv] (let [r (run argv)] (str/trim (first (s/text-lines (str (:err r) (:out r)))))))

(defn- classes [tcp]
  (let [srcs (sources)
        port (c-files (s/join ejt "wasi-port"))
        names ["tpatch" "tpatch-gc" "overlay" "spatch" "driver"]
        k (key-of (concat [(version-line [javac "-version"])] (map :sha (pins-of "jar" "tcp"))
                          (map (fn [p] (str (subs p (count repo)) " " (file-sha p)))
                               (concat (mapcat #(get srcs %) names) port))))]
    (entry "seat-classes" k
           (fn [t]
             (doseq [nm names]
               (run! (str "javac " nm)
                     (concat [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join t nm) "-cp" (str/join ":" tcp)]
                             (get srcs nm))))
             (let [od (s/join t "overlay/org/teavm/backend/c")]
               (s/mkdirs! od)
               (doseq [p port] (spit (s/join od (last (str/split p #"/"))) (slurp-bytes p))))))))

(def clang-flags ["--target=wasm32-wasip1" "-O2" "-w" "-iquote" "." "-D_WASI_EMULATED_MMAN" "-D_WASI_EMULATED_SIGNAL"
                  "-D_WASI_EMULATED_PROCESS_CLOCKS" "-mllvm" "-wasm-enable-sjlj" "-mllvm" "-wasm-use-legacy-eh=false"
                  "all.c" "-lwasi-emulated-mman" "-lwasi-emulated-signal" "-lwasi-emulated-process-clocks" "-lsetjmp"
                  "-Wl,--stack-first" "-Wl,-z,stack-size=8388608" "-Wl,--max-memory=1073741824"
                  "-Wl,--export=vs_seat_alloc" "-Wl,--export=vs_seat_answer" "-Wl,--export=vs_seat_out"])

(defn- seat! [cls tcp sdk list out jars members at]
  (let [w (s/join cache (str "tmp-seat-" (now-ms)))
        vsd (str (subs out 0 (- (count out) 5)) ".vs-src")
        cp (fn [& xs] (str/join ":" (flatten xs)))]
    (s/mkdirs! (s/join w "src"))
    (when (s/exists? vsd) (s/rm-tree! vsd))
    (s/mkdirs! vsd)
    (doseq [l (filter (fn [l] (s/starts? l "SEAT-WITHOUT")) (s/text-lines (:out
     (run! "GenSeat" [java "-cp" (cp [(s/join cls "driver")] tcp jars) "sister.GenSeat" list (s/join w "src/SeatDispatch.java") vsd
                          (or members (s/join w "members.none")) (or at "")]))))]
      (println l))
    (spit (s/join w "src/SisterSeat.java") (slurp (s/join here "seat/SisterSeat.java")))
    (run! "javac the seat" [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join w "app") "-cp" (cp [(s/join cls "spatch")] tcp jars)
                            (s/join w "src/SisterSeat.java") (s/join w "src/SeatDispatch.java")])
    (run! "TeaVM C generation"
          [java "-Xmx3g" "-cp" (cp (map #(s/join cls %) ["overlay" "tpatch-gc" "spatch" "tpatch"]) tcp jars
                                   [(s/join cls "driver") (s/join w "app")])
           "sister.Build" "SisterSeat" (s/join w "c") "2"])
    (spit (s/join w "c/vsbridge.h") (slurp (s/join here "c/vsbridge.h")))
    (run! "clang" (concat [(s/join sdk "bin/clang")] clang-flags ["-o" out]) {:cwd (s/join w "c")})
    (s/rm-tree! w)
    vsd))

(defn main []
  (when (< (count args) 3)
    (fail "usage: seat-build.wasm <repo-root> <classes.txt> <out.wasm> [<jar> …]"))
  (s/mkdirs! cache)
  (let [list (nth args 1) out (nth args 2)
        opt (fn [k] (some (fn [a] (when (s/starts? a k) (subs a (count k)))) (drop 3 args)))
        jars (vec (remove (fn [a] (s/starts? a "--")) (drop 3 args)))
        tcp (mapv jar (pins-of "jar" "tcp"))
        cls (classes tcp)
        vsd (seat! cls tcp (wasi-sdk) list out jars (opt "--members=") (opt "--at="))]
    (println (str "SEAT " out))
    (println (str "SEAT-SRC " vsd))
    (println "SEAT ok")
    0))

(let [code (try (main) (catch :default e (println (str "SEAT FAIL " (ex-message e))) 1))]
  (when (not= code 0) (System/exit code)))
