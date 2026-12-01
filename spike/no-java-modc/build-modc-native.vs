(ns vs.tool.build-modc-native
  "build-modc-native — the module compiler (ModC: Endive's wasm parser + the C emitter) as ONE NATIVE EXECUTABLE, so
   vs-aot emits a never-seen module's C with no JVM (docs/bazel-lanes/no-java-newprog/DESIGN.md). Run on a machine
   WITH a JDK, once per toolchain id and host; the product goes into a content store the no-JDK machine reads:

     vs-aot --host --inherit-env --dir /::/ build-modc-native.wasm <repo-root> <store-dir>

   It is the same ModC, not a second compiler: Track B's driver (spike/endive-jit-teavm/driver ejt.Build, TeaVM 0.14.1's
   C target) translates spike.modc.ModC with Track B's teavm-patches, the chicory spike's sister C-backend classes, and
   this lane's classlib patches (spike/no-java-modc/teavm-patches: SHA-1/SHA-256 MessageDigest, HexFormat, %n,
   System.exit, + the sister TRuntime, TObject (the primitive-array clone fix, docs/chicory-selfhost/STATUS.md "A TeaVM
   defect the inlining exposed") and DigestInputStream); cc builds the C. THE GATE IS IN THE BUILD: before it is
   published, the native modc and the JVM ModC emit Track B's pinned fixture program (test/fixtures/prog.wasm.gz) and
   the tree's front (src/vs/main/front.wasm + .names), and every emitted file must be byte-identical, or nothing is
   published (exit 1, `MODC-NATIVE FAIL <why>`).

   Product: <store>/modc-native/<toolchain id>/<HOST>/modc (+ modc.inputs: every input's sha256), where the toolchain
   id and HOST are `vs-aot --law`'s — the key vs-aot.c's native_translator() looks up. Work cache:
   $MODC_NATIVE_CACHE, default $HOME/.cache/vs/modc-native (<name>-<key> entries, built in tmp, renamed into place).
     EJT_M2            a Maven repository (read only)  default $HOME/.m2/repository
     JAVA, JAVAC, CC   default java, javac, cc on PATH
   Prints `MODC-NATIVE ok <path>` and exits 0."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- env [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
(def repo (or (first *command-line-args*) (env "PWD" "/")))
(def store (second *command-line-args*))
(def ejt (s/join repo "spike/endive-jit-teavm"))
(def lane (s/join repo "spike/no-java-modc"))
(def aot (s/join repo "spike/chicory-selfhost/aot/out/vs-aot"))
(def cache (env "MODC_NATIVE_CACHE" (str (env "HOME" "/root") "/.cache/vs/modc-native")))
(def m2 (env "EJT_M2" (str (env "HOME" "/root") "/.m2/repository")))
(def java (env "JAVA" "java"))
(def javac (env "JAVAC" "javac"))
(def cc (env "CC" "cc"))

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

(def sister (s/join repo "spike/chicory-selfhost/sister-patches"))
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
   "modc" [(s/join repo "spike/chicory-selfhost/emit-c/spike/modc/ModC.java")
           (s/join repo "spike/chicory-selfhost/endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java")]})
(def services (s/join lane "teavm-patches/plugin/META-INF/services/org.teavm.vm.spi.TeaVMPlugin"))

(defn- version-line [argv] (let [r (run argv)] (str/trim (first (s/text-lines (str (:err r) (:out r)))))))

(defn- classes [tcp jar]
  (let [srcs (sources)
        k (key-of (concat [(version-line [javac "-version"]) (file-sha jar) (file-sha services)] (map file-sha tcp)
                          (map (fn [p] (str (subs p (count repo)) " " (file-sha p))) (mapcat val (sort srcs)))))
        cp (fn [& xs] (str/join ":" (flatten xs)))]
    (entry "classes" k
           (fn [t]
             (doseq [nm ["driver" "tpatch" "tpatch-gc" "overlay" "njcl" "njplug"]]
               (run! (str "javac " nm) (concat [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join t nm) "-cp" (cp tcp)]
                                               (get srcs nm))))
             (run! "javac modc" (concat [javac "-nowarn" "-encoding" "UTF-8" "-d" (s/join t "modc") "-cp" jar]
                                        (get srcs "modc")))
             (s/mkdirs! (s/join t "njplug/META-INF/services"))
             (spit (s/join t "njplug/META-INF/services/org.teavm.vm.spi.TeaVMPlugin") (slurp services))))))

;; TeaVM's C for ModC, then cc. The heap: 64..2047 MiB (ModC's emit of the largest module needs ~1.3 GB, vs-aot.c's
;; EMIT_HEAP_FLOOR_MB note; ejt.Build multiplies MiB in an int, so 2047 is the most it can take)
(def cc-flags ["-O2" "-w" "all.c" "-o" "modc" "-lm" "-lrt" "-pthread"])
(defn- native [cls tcp jz jar]
  (let [k (key-of (concat [cls (version-line [java "-version"]) (version-line [cc "--version"])] cc-flags))]
    (entry "modc" k
           (fn [t]
             (let [c (s/join t "c")
                   cp (str/join ":" (concat (map #(s/join cls %) ["overlay" "tpatch-gc" "tpatch" "njcl" "njplug"]) tcp jz
                                            [(s/join cls "driver") (s/join cls "modc") jar]))
                   r (run! "TeaVM C generation" [java "-Xmx4g" "-Dejt.minHeapMiB=64" "-Dejt.maxHeapMiB=2047" "-cp" cp
                                                 "ejt.Build" "spike.modc.ModC" c "c" "2"])]
               (println (str "MODC-NATIVE teavm " (last (s/text-lines (str (:out r))))))
               (run! "cc" (concat [cc] cc-flags) {:cwd c})
               (s/rename! (s/join c "modc") (s/join t "modc"))
               (s/rm-tree! c))))))

(defn- emit [argv dir]
  (s/rm-tree! dir)
  (s/mkdirs! dir)
  (let [t0 (now-ms)] (run! (str "emit " (first argv)) argv) (- (now-ms) t0)))

(defn- same-tree!
  "every file of a is in b with the same bytes, and b has no other file"
  [what a b]
  (let [na (sort (s/list-dir a)) nb (sort (s/list-dir b))]
    (when-not (= na nb) (fail what ": the native modc wrote other files than the JVM's (" (count nb) " vs " (count na) ")"))
    (doseq [n na]
      (when-not (= (file-sha (s/join a n)) (file-sha (s/join b n)))
        (fail what ": " n " differs between the JVM ModC and the native modc")))
    (count na)))

(defn- gate! [modc cls jar work]
  (let [prog (s/join work "prog.wasm")
        gz (s/join work "prog.wasm.gz")
        front (s/join repo "src/vs/main/front")]
    (spit gz (slurp-bytes (s/join ejt "test/fixtures/prog.wasm.gz")))
    (run! "gzip" ["gzip" "-d" "-f" gz])
    (doseq [[nm wasm extra] [["prog" prog []] ["front" (str front ".wasm") ["--names" (str front ".names")]]]]
      (let [jd (s/join work (str nm "-jvm")) nd (s/join work (str nm "-native"))
            jms (emit (concat [java "-Xss64m" "-Xmx2g" "-XX:+UseSerialGC" "-cp" (str (s/join cls "modc") ":" jar)
                               "spike.modc.ModC" wasm (s/join jd "module.c") "--split" "8"] extra) jd)
            nms (emit (concat [modc wasm (s/join nd "module.c") "--split" "8"] extra) nd)
            n (same-tree! nm jd nd)]
        (println (str "MODC-NATIVE gate " nm ": " n " files byte-identical; JVM " jms " ms, native " nms " ms"))
        (s/rm-tree! jd)
        (s/rm-tree! nd)))))

(defn main []
  (try
    (when-not store (fail "usage: build-modc-native <repo-root> <store-dir>"))
    (s/mkdirs! cache)
    (let [law (s/text-lines (str (:out (run! "vs-aot --law" [aot "--law"]))))
          tid (first law)
          hostname (let [h (nth law 2)] (subs h 0 (str/last-index-of h ".")))
          jar (str/trim (str (:out (run! "vs-aot --jar" [aot "--jar"]))))
          tcp (jars "tcp") jz (jars "jzlib")
          cls (classes tcp jar)
          d (native cls tcp jz jar)
          modc (s/join d "modc")
          work (s/join cache (str "gate-" (now-ms)))]
      (s/mkdirs! work)
      (gate! modc cls jar work)
      (s/rm-tree! work)
      (let [dst (s/join store (str "modc-native/" tid "/" hostname))
            tmp (str dst ".tmp-" (now-ms))]
        (s/mkdirs! tmp)
        (run! "cp" ["cp" modc (s/join tmp "modc")])
        (spit (s/join tmp "modc.inputs")
              (str "toolchain " tid "\nhost " hostname "\nmodc " (file-sha modc) "\nclasses " cls "\n"
                   (str/join (map (fn [p] (str (file-sha p) "  " (subs p (count repo)) "\n")) (mapcat val (sort (sources)))))))
        (s/rm-tree! dst)
        (s/rename! tmp dst)
        (println (str "MODC-NATIVE ok " (s/join dst "modc")))
        0))
    (catch :default e
      (println (str "MODC-NATIVE FAIL " (ex-message e)))
      1)))

(let [code (main)]
  (when (not= code 0) (System/exit code)))
