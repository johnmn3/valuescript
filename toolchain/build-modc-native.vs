(ns vs.tool.build-modc-native
  "build-modc-native — the module compiler (ModC: Endive's wasm parser + the C emitter) and the interpreter tier's
   translator (ModI: wasm → IR), each as ONE NATIVE EXECUTABLE, so vs-aot emits a never-seen module's C and IR with no JVM (docs/bazel-lanes/no-java-newprog/DESIGN.md). Run on a machine
   WITH a JDK, once per toolchain id and host; the product goes into a content store the no-JDK machine reads:

     vs-aot --host --inherit-env --dir /::/ build-modc-native.wasm <repo-root> <store-dir>

   It is the same ModC, not a second compiler: Track B's driver (src/engine/endive-jit-teavm/driver ejt.Build, TeaVM 0.14.1's
   C target) translates spike.modc.ModC with Track B's teavm-patches, the chicory spike's sister C-backend classes, and
   this lane's classlib patches (src/engine/no-java-modc/teavm-patches: SHA-1/SHA-256 MessageDigest, HexFormat, %n,
   System.exit, + the sister TRuntime, TObject (the primitive-array clone fix, docs/chicory-selfhost/STATUS.md "A TeaVM
   defect the inlining exposed") and DigestInputStream); cc builds the C. THE GATE IS IN THE BUILD: before it is
   published, the native modc and the JVM ModC emit Track B's pinned fixture program (test/fixtures/prog.wasm.gz) and
   the tree's front (src/vs/main/front.wasm + .names), and every emitted file must be byte-identical, or nothing is
   published (exit 1, `MODC-NATIVE FAIL <why>`).

   Products: <store>/modc-native/<toolchain id>/<HOST>/modc and <store>/modi-native/<translator id>/<HOST>/modi (each
   + <name>.inputs: every input's sha256), where the ids and HOST are `vs-aot --law` / `--translator-id`'s — the key vs-aot.c's native_translator() looks up. Work cache:
   $MODC_NATIVE_CACHE, default $HOME/.cache/vs/modc-native (<name>-<key> entries, built in tmp, renamed into place).
     EJT_M2            a Maven repository (read only)  default $HOME/.m2/repository
     JAVA, JAVAC, CC   default java, javac, cc on PATH
     MODC_NATIVE_CROSS_HOST, MODC_NATIVE_CROSS_CC, MODC_NATIVE_CROSS_ENV   another host's translators as well (below)
   Prints `MODC-NATIVE ok <path>` and exits 0."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- env [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
(def repo (or (first *command-line-args*) (env "PWD" "/")))
(def store (second *command-line-args*))
(def ejt (s/join repo "src/engine/endive-jit-teavm"))
(def lane (s/join repo "src/engine/no-java-modc"))
(def aot (s/join repo "src/engine/aot/out/vs-aot"))
(def cache (env "MODC_NATIVE_CACHE" (str (env "HOME" "/root") "/.cache/vs/modc-native")))
(def m2 (env "EJT_M2" (str (env "HOME" "/root") "/.m2/repository")))
(def java (env "JAVA" "java"))
(def javac (env "JAVAC" "javac"))
(def cc (env "CC" "cc"))
;; another host's translators as well, once this host's passed the gate: its name (darwin-aarch64) and a cc that makes
;; its programs (aot/out/cc-wasm-boot), with that cc's own environment as NAME=value words (VS_CC_WASM_TARGET, VS_CC_WASM,
;; SDKROOT), which no other step sees. They are compiled from the C the gate proved
;; and not run here: that host's own gate runs them.
(def cross-host (env "MODC_NATIVE_CROSS_HOST" nil))
(def cross-cc (env "MODC_NATIVE_CROSS_CC" nil))
(def cross-env (into {} (map (fn [w] (let [i (str/index-of w "=")] [(subs w 0 i) (subs w (inc i))]))
                             (remove #(= "" %) (str/split (env "MODC_NATIVE_CROSS_ENV" "") #" ")))))
(def cpsep (env "MODC_CP_SEP" ":"))   ; a Java class path's separator (";" on Windows)

(defn- fail [& xs] (throw (ex-info (apply str xs) {})))
(defn- run [argv & [opts]] (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null} opts)))
(defn- run! [what argv & [opts]]
  (let [r (run argv opts)]
    (when-not (= 0 (:exit r))
      (fail what " failed (rc " (:exit r) "): " (subs (str (:err r) (:out r)) 0 (min 2000 (count (str (:err r) (:out r)))))))
    r))
(defn- file-sha [p] (when (s/exists? p) (first (str/split (str (:out (run! "sha256sum" ["sha256sum" p]))) #" "))))
(defn- key-of [parts] (subs (s/sha (str/join "\n" parts)) 0 16))
(defn- now-ms [] (quot (System/nanoTime) 1000000))

(defn- java-files [d]
  (sort (mapcat (fn [n] (let [p (s/join d n)]
                          (cond (s/dir? p) (java-files p) (str/ends-with? n ".java") [p] :else [])))
                (s/list-dir d))))

(defn- entry [nm k build!]
  (let [final (s/join cache (str nm "-" k))]
    (when-not (s/exists? final)
      (let [t (s/join cache (str "tmp-" nm "-" (now-ms)))]
        (s/mkdirs! t)
        (build! t)
        (s/rename! t final)))
    final))

;; Track B's pinned jars (test/fixtures/pins.txt): TeaVM 0.14.1 (tcp) and jzlib, from $EJT_M2, sha-checked
(def pins
  (vec (keep (fn [l] (let [t (str/trim l)]
                       (when (and (not= t "") (not (s/starts? t "#")))
                         (let [[kind nm sha ref] (str/split t #" ")] {:kind kind :name nm :sha sha :ref ref}))))
             (s/text-lines (slurp (s/join ejt "test/fixtures/pins.txt"))))))
(defn- jars [nm]
  (mapv (fn [p] (let [f (s/join m2 (:ref p))]
                  (when-not (= (:sha p) (file-sha f)) (fail "jar " (:ref p) " is not in " m2 " with its pin's sha " (:sha p)))
                  f))
        (filter #(and (= "jar" (:kind %)) (= nm (:name %))) pins)))

(def encoding (s/join repo "src/engine/endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java"))
(def sister (s/join repo "src/engine/sister-patches"))
(def sister-c (s/join sister "fork/core/src/main/java/org/teavm/backend/c"))
(defn- sources []
  {"driver" (java-files (s/join ejt "driver"))
   "tpatch" (remove #(str/ends-with? % "/runtime/GC.java") (java-files (s/join ejt "teavm-patches")))
   "tpatch-gc" (filter #(str/ends-with? % "/runtime/GC.java") (java-files (s/join ejt "teavm-patches")))
   "overlay" (concat [(s/join sister-c "CTarget.java") (s/join sister-c "generate/ClassGenerator.java")
                      (s/join sister-c "generate/StringPoolGenerator.java")]
                     (java-files (s/join sister-c "intrinsic/reflection")))
   "njcl" (concat (java-files (s/join lane "teavm-patches/classlib"))
                  [(s/join sister "fork/classlib/src/main/java/org/teavm/classlib/java/lang/TRuntime.java")
                   (s/join sister "fork/classlib/src/main/java/org/teavm/classlib/java/lang/TObject.java")
                   (s/join sister "stubs/org/teavm/classlib/java/security/TDigestInputStream.java")])
   "njplug" (java-files (s/join lane "teavm-patches/plugin"))
   "modc" [(s/join repo "src/engine/emit-c/spike/modc/ModC.java") encoding]
   ;; ModI is compiled with every source of the module compiler's directory, as vs-aot.c ir_object does
   "modall" (concat (java-files (s/join repo "src/engine/emit-c/spike/modc")) [encoding])})
(def services (s/join lane "teavm-patches/plugin/META-INF/services/org.teavm.vm.spi.TeaVMPlugin"))

(defn- version-line [argv] (let [r (run argv)] (str/trim (first (s/text-lines (str (:err r) (:out r)))))))

(defn- classes [tcp jar]
  (let [srcs (sources)
        k (key-of (concat [(version-line [javac "-version"]) (file-sha jar) (file-sha services)] (map file-sha tcp)
                          (map (fn [p] (str (subs p (count repo)) " " (file-sha p))) (mapcat val (sort srcs)))))
        cp (fn [& xs] (str/join cpsep (flatten xs)))]
    (entry "classes" k
           (fn [t]
             (doseq [nm ["driver" "tpatch" "tpatch-gc" "overlay" "njcl" "njplug"]]
               (run! (str "javac " nm) (concat [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join t nm) "-cp" (cp tcp)]
                                               (get srcs nm))))
             (doseq [nm ["modc" "modall"]]
               (run! (str "javac " nm) (concat [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join t nm) "-cp" jar] (get srcs nm))))
             (s/mkdirs! (s/join t "njplug/META-INF/services"))
             (spit (s/join t "njplug/META-INF/services/org.teavm.vm.spi.TeaVMPlugin") (slurp services))))))

;; TeaVM's C for a main class (ModC or ModI), then cc. The heap: 64..2047 MiB (ModC's emit of the largest module needs
;; ~1.3 GB, vs-aot.c's EMIT_HEAP_FLOOR_MB note; ejt.Build multiplies MiB in an int, so 2047 is the most it can take,
;; and a heap past 2 GiB is no way round that: TeaVM 0.14.1 GC keeps free-chunk sizes in an int — modi built with
;; teavm_initHeap at 3072 and 4096 MiB segfaults (rc 139) on the front. ModI fits since its per-function Out starts
;; at 256 B, not 64 KiB, DESIGN.md §6).
;; The libraries by host: -lrt is Linux's alone (macOS has none; mingw-w64 has none).
;; Windows: MSVC (CC=cl) — TeaVM's C takes its Windows branches (TEAVM_WINDOWS) only under _MSC_VER; mingw-w64 gcc is
;; __GNUC__, so TEAVM_UNIX, whose mmap/timer_create/SIGRTMIN mingw has not. macOS: no <uchar.h> and no POSIX timers —
;; src/engine/no-java-modc/darwin/uchar.h on the include path and darwin/fiber.c over the generated one (DESIGN.md §7).
(defn- cc-flags [hostname out]
  (if (s/starts? hostname "windows")
    ["-nologo" "-O2" "-w" "-std:c11" "all.c" (str "-Fe:" out)]
    (concat ["-O2" "-w"] (when (s/starts? hostname "darwin") ["-I" (s/join lane "darwin")])
            ["all.c" "-o" out "-lm"] (when (s/starts? hostname "linux") ["-lrt"]) ["-pthread"])))
(defn- exe [hostname nm] (if (s/starts? hostname "windows") (str nm ".exe") nm))
;; TeaVM's C for the main class, kept: every host's program is compiled from the same C (darwin's fiber.c replaced), so
;; the bytes the gate proves on this host are those of the translator a cross-built one is made of.
(defn- c-dir [nm main dir cls tcp jz jar]
  (entry (str nm "-c") (key-of [nm main dir cls (version-line [java "-version"])])
         (fn [t]
           (let [c (s/join t "c")
                 ;; njcl before tpatch: Track B's folder has its own MessageDigest since (SHA-256 alone), and
                 ;; ModC names a long label by SHA-1 (hex16), so the front's emit died in it (2026-12-24)
                 cp (str/join cpsep (concat (map #(s/join cls %) ["overlay" "tpatch-gc" "njcl" "tpatch" "njplug"])
                                            tcp jz [(s/join cls "driver") (s/join cls dir) jar]))
                 r (run! (str "TeaVM C generation of " main)
                         [java "-Xmx4g" "-Dejt.minHeapMiB=64" "-Dejt.maxHeapMiB=2047" "-cp" cp
                          "ejt.Build" main c "c" "2"])]
             (println (str "MODC-NATIVE teavm " (last (s/text-lines (str (:out r))))))))))
(defn- native [nm main dir cls tcp jz jar hostname cc cc-env]
  (let [out (exe hostname nm)
        gen (c-dir nm main dir cls tcp jz jar)
        k (key-of (concat [gen hostname cc (file-sha cc) (version-line [cc "--version"]) (pr-str (sort cc-env))]
                          (cc-flags hostname out)))]
    (s/join (entry nm k
                   (fn [t]
                     (let [c (s/join t "c")]
                       (run! "cp" ["cp" "-R" (s/join gen "c") c])
                       (when (s/starts? hostname "darwin") (spit (s/join c "fiber.c") (slurp (s/join lane "darwin/fiber.c"))))
                       (run! (str "cc " nm) (concat [cc] (cc-flags hostname out)) {:cwd c :env cc-env})
                       (s/rename! (s/join c out) (s/join t out))
                       (s/rm-tree! c))))
            out)))

(defn- emit [argv dir]
  (s/rm-tree! dir)
  (s/mkdirs! dir)
  (let [t0 (now-ms)] (run! (str "emit " (first argv)) argv) (- (now-ms) t0)))

(defn- same-tree!
  "every file of a is in b with the same bytes, and b has no other file"
  [what a b]
  (let [na (sort (s/list-dir a)) nb (sort (s/list-dir b))]
    (when-not (= na nb) (fail what ": the native translator wrote other files than the JVM's (" (count nb) " vs " (count na) ")"))
    (doseq [n na]
      (when-not (= (file-sha (s/join a n)) (file-sha (s/join b n)))
        (fail what ": " n " differs between the JVM translator and the native one")))
    (count na)))

(defn- gate!
  "THE GATE: each translator and its JVM original on Track B's pinned prog fixture and on the tree's front: ModC's C
   (the front with its names) and ModI's IR, every file byte-identical"
  [modc modi cls jar work]
  (let [prog (s/join work "prog.wasm")
        gz (s/join work "prog.wasm.gz")
        front (s/join repo "src/vs/main/front")
        jvm (fn [dir main] [java "-Xss64m" "-Xmx2g" "-XX:+UseSerialGC" "-cp" (str (s/join cls dir) cpsep jar) main])]
    (spit gz (slurp-bytes (s/join ejt "test/fixtures/prog.wasm.gz")))
    (run! "gzip" ["gzip" "-d" "-f" gz])
    (doseq [[nm wasm extra] [["prog" prog []] ["front" (str front ".wasm") ["--names" (str front ".names")]]]]
      (let [jd (s/join work (str nm "-c-jvm")) nd (s/join work (str nm "-c-native"))
            jms (emit (concat (jvm "modc" "spike.modc.ModC") [wasm (s/join jd "module.c") "--split" "8"] extra) jd)
            nms (emit (concat [modc wasm (s/join nd "module.c") "--split" "8"] extra) nd)
            n (same-tree! (str nm " (ModC)") jd nd)]
        (println (str "MODC-NATIVE gate modc " nm ": " n " files byte-identical; JVM " jms " ms, native " nms " ms"))
        (s/rm-tree! jd)
        (s/rm-tree! nd))
      (let [jd (s/join work (str nm "-i-jvm")) nd (s/join work (str nm "-i-native"))
            jms (emit (concat (jvm "modall" "spike.modc.ModI") [wasm (s/join jd "module.vsi")]) jd)
            nms (emit [modi wasm (s/join nd "module.vsi")] nd)
            n (same-tree! (str nm " (ModI)") jd nd)]
        (println (str "MODC-NATIVE gate modi " nm ": " n " file byte-identical (" (file-sha (s/join nd "module.vsi"))
                      "); JVM " jms " ms, native " nms " ms"))
        (s/rm-tree! jd)
        (s/rm-tree! nd)))))

(defn- publish! [what id hostname f inputs]
  (let [dst (s/join store (str what "/" id "/" hostname))
        tmp (str dst ".tmp-" (now-ms))
        nm (last (str/split f #"/"))]
    (s/mkdirs! tmp)
    (run! "cp" ["cp" f (s/join tmp nm)])
    (spit (s/join tmp (str nm ".inputs")) (str "id " id "\nhost " hostname "\n" nm " " (file-sha f) "\n" inputs))
    (s/rm-tree! dst)
    (s/rename! tmp dst)
    (println (str "MODC-NATIVE ok " (s/join dst nm) " " (file-sha f)))))

(defn main []
  (try
    (when-not store (fail "usage: build-modc-native <repo-root> <store-dir>"))
    (s/mkdirs! cache)
    (let [law (s/text-lines (str (:out (run! "vs-aot --law" [aot "--law"]))))
          tid (first law)
          trid (str/trim (str (:out (run! "vs-aot --translator-id" [aot "--translator-id"]))))
          hostname (let [h (nth law 2)] (subs h 0 (str/last-index-of h ".")))
          jar (str/trim (str (:out (run! "vs-aot --jar" [aot "--jar"]))))
          tcp (jars "tcp") jz (jars "jzlib")
          cls (classes tcp jar)
          modc (native "modc" "spike.modc.ModC" "modc" cls tcp jz jar hostname cc {})
          modi (native "modi" "spike.modc.ModI" "modall" cls tcp jz jar hostname cc {})
          work (s/join cache (str "gate-" (now-ms)))
          inputs (str "classes " cls "\n"
                      (str/join (map (fn [p] (str (file-sha p) "  " (subs p (count repo)) "\n")) (mapcat val (sort (sources))))))]
      (s/mkdirs! work)
      (gate! modc modi cls jar work)
      (s/rm-tree! work)
      (publish! "modc-native" tid hostname modc inputs)
      (publish! "modi-native" trid hostname modi inputs)
      (when cross-host
        (when-not cross-cc (fail "MODC_NATIVE_CROSS_HOST=" cross-host " needs MODC_NATIVE_CROSS_CC"))
        (publish! "modc-native" tid cross-host
                  (native "modc" "spike.modc.ModC" "modc" cls tcp jz jar cross-host cross-cc cross-env) inputs)
        (publish! "modi-native" trid cross-host
                  (native "modi" "spike.modc.ModI" "modall" cls tcp jz jar cross-host cross-cc cross-env) inputs))
      0)
    (catch :default e
      (println (str "MODC-NATIVE FAIL " (ex-message e)))
      1)))

(let [code (main)]
  (when (not= code 0) (System/exit code)))
