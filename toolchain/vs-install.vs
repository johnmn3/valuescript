(ns vs.tool.vs-install
  "vs-install — build an installer that ships an app precompiled (wasm and its universal C) with the universal C
   launcher (Release R5; docs/release/INSTALLERS.md). Run on the universal launcher with the bridge on and `/`
   preopened, as `vs build` runs toolchain/vs-build.vs and R4's `vs dist` runs toolchain/dist.vs — the build spawns
   `vs compile`, `vs-aot --build`, `cp` and `tar` through vs.host's proc family:

     <vs>/src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ <vs-install.wasm> \\
         build <vs> <app.vs> <out-dir> [--lib <lib.jar>]…
         the app's directory is the working directory (its deps.edn, when present, resolved by `clojure -Spath` into
         VS_CLJ_ROOTS); <out-dir> absent or empty. Writes <out-dir>/app/<name>.wasm and .names (vs compile), the
         module's universal C <out-dir>/cache/<key>/c (vs-aot --build: emitted once on this machine, where the JVM
         toolchain is), the launcher <out-dir>/bin/<name> (vs-aot, its INSTALLED APP mode) and bin/vs-load, the
         toolchain id's inputs <out-dir>/toolchain/ (vsmod.h, ModC.java, the Endive patch, pins.sha256),
         app/META-INF/vs/caps.edn (build-proof/prove-module!), lib/<jar>, INSTALL.edn, then <out-dir>.tar.gz. The
         native object built here ships too, at <out-dir>/toolchain/aot/prebuilt/<key>/<host>/module.so (the
         launcher's in-place prebuilt, vs.toolchain.install-objs), so the first run on this host and toolchain
         compiles nothing and needs no cc.
         <name> is <out-dir>'s last component.
     … check <vs> <dir>
         THE SHIP GATE (after build, and on an unpacked copy): INSTALL.edn reads; the module's sha256 is recorded;
         its proven caps are caps.edn's; the toolchain inputs give INSTALL.edn's toolchain id (vs-aot --toolchain-id
         with VS_AOT_DIR=<dir>/toolchain/aot); the key recomputed here from it, the module and its names is the
         shipped cache/<key>/c; the shipped native object is at the lookup path for that key, with INSTALL.edn's
         sha256 and size; bin/<name> and bin/vs-load are present; every lib jar's sha256 is recorded and the jar
         re-proves (release/prove-jar) to INSTALL.edn's caps for it, within the module's proven caps.

   On the user's machine `<I>/bin/<name> [args]` is the whole run: the first compiles cache/<key>/c with the host's cc
   (vs-aot tier 2, no JVM) into cache/<key>/<host>.<recipe8>/module.so, every later run execs it (tier 1).
   Provenance: the steps are vs-aot's (src/engine/aot/vs-aot.c, its cache law), vs compile, build-proof/
   prove-module!, release/prove-jar (a lib jar is re-proven, never taken on its caps.edn: release-model G8),
   sha256/hex, unchanged; the shape is toolchain/dist.vs's (R4). Exit 0 · 1 · 2."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.install-objs :as objs]
            [vs.toolchain.release :as release]
            [vs.toolchain.sha256 :as sha]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (str/starts-with? p "/") p (str pwd "/" p)))

(defn- parent [p] (let [i (str/last-index-of p "/")] (if (or (nil? i) (= i 0)) "/" (subs p 0 i))))

(defn- base [p] (let [i (str/last-index-of p "/")] (if (nil? i) p (subs p (inc i)))))

(defn- fail! [msg] (throw (ex-info msg {})))

(defn- read-bytes [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))

(defn- exists? [p] (not (number? (wasi/path-filestat p))))

(defn- write! [p s]
  (let [e (wasi/path-write p s 0)] (when-not (= e 0) (fail! (str "cannot write " p " (errno " e ")")))))

(defn- now [] (System/currentTimeMillis))

(defn- secs [t0] (let [ms (- (now) t0)] (str (quot ms 1000) "." (let [r (str (rem ms 1000))] (str (subs "000" (count r)) r)) " s")))

(defn- run! [what argv opts]
  (let [t0 (now)
        r (h/proc-run argv (merge {:in :null :out :inherit :err :inherit} opts))]
    (when-not (= 0 (:exit r))
      (fail! (str what " failed (exit " (:exit r) "): " (str/join " " (take 8 argv)) (when (> (count argv) 8) " …"))))
    (println (str "vs-install: " what " " (secs t0)))
    r))

(defn- aot-dir [vs] (str vs "/src/engine/aot"))

;; the toolchain id's inputs (vs-aot.c toolchain_id, pin_of, encoding_patch), relative to the spike directory: the
;; installer keeps the same layout under toolchain/, so VS_AOT_DIR=<I>/toolchain/aot gives the same id
(def ^:private tc-inputs
  ["aot/vsmod.h" "emit-c/spike/modc/ModC.java" "endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java"
   "pins.sha256"])

(defn- edn-set [s] (str "#{" (str/join " " (map pr-str (sort s))) "}"))

(defn- key-of
  "vs-aot.c native_object's key (vs.toolchain.install-objs/key-of)"
  [tid wasm-bytes names-bytes]
  (objs/key-of tid wasm-bytes names-bytes))

(defn- toolchain-id [vs aotdir]
  (str/trim (:out (run! "toolchain id" [(str (aot-dir vs) "/out/vs-aot") "--toolchain-id"]
                        {:out :capture :env {"VS_AOT_DIR" aotdir}}))))

;; ── build ────────────────────────────────────────────────────────────────────────────────────────

(declare build-proved!)

(defn- build! [vs src out libs]
  (let [t-all (now)
        vs (abs-path vs) src (abs-path src) out (abs-path out) libs (mapv abs-path libs)
        aot (aot-dir vs)]
    (when (exists? (str out "/INSTALL.edn")) (fail! (str out "/INSTALL.edn already exists — build into an absent or empty directory")))
    (when-not (exists? (str aot "/out/vs-aot")) (fail! (str "no launcher " aot "/out/vs-aot — build it: cc -o " aot "/out/build " aot "/build.c && " aot "/out/build")))
    ;; 0. G8: every --lib jar is re-proven BEFORE anything is created or compiled, so a refused jar refuses the build
    ;; with no output tree at all (release/prove-lib-jars names the jar and the capability)
    (let [proved (mapv (fn [j p] (assoc p :path j)) libs
                       (try (release/prove-lib-jars (mapv (fn [j] {:path j :bytes (read-bytes j)}) libs))
                            (catch Exception e (fail! (ex-message e)))))]
      (doseq [p proved, w (:warnings p)] (println (str "vs-install: " (:path p) ": " (:line w))))
      (build-proved! vs src out proved t-all))))

(defn- build-proved! [vs src out proved t-all]
  (let [name (base out)
        aot (aot-dir vs)
        wasm (str out "/app/" name ".wasm")
        names (str out "/app/" name ".names")]
    (run! "mkdir" ["mkdir" "-p" (str out "/app/META-INF/vs") (str out "/bin") (str out "/lib") (str out "/cache")] {})
    ;; 1. the wasm: vs compile, on the leg (VS_ENGINE=wasmtime), against the deps.edn roots when the app has one
    (let [roots (when (exists? (str pwd "/deps.edn"))
                  (str/trim (:out (run! "clojure -Spath" ["clojure" "-Spath"] {:out :capture :cwd pwd}))))]
      (run! "vs compile" [(str vs "/bin/vs") "compile" src "-o" wasm]
            {:cwd pwd :env (merge {"VS_ENGINE" "wasmtime"} (when roots {"VS_CLJ_ROOTS" roots}))}))
    ;; 2. the universal C: vs-aot --build (tier 3 here, once per module and toolchain), then the key's c/ shipped
    (let [obj (str/trim (:out (run! "vs-aot --build" [(str aot "/out/vs-aot") "--build" wasm] {:out :capture})))
          keydir (parent (parent obj))
          key (base keydir)
          wb (read-bytes wasm)
          nb (read-bytes names)
          tid (toolchain-id vs (str aot))
          _ (when-not (= key (key-of tid wb nb)) (fail! (str "vs-aot's key " key " is not the one recomputed from its law")))
          _ (run! "mkdir" ["mkdir" "-p" (str out "/cache/" key)] {})
          _ (run! "copy universal C" ["cp" "-r" (str keydir "/c") (str out "/cache/" key "/c")] {})
          ;; 3. the launcher and the toolchain id's inputs
          _ (run! "copy launcher" ["cp" "-p" (str aot "/out/vs-aot") (str out "/bin/" name)] {})
          _ (run! "copy loader" ["cp" "-p" (str aot "/out/vs-load") (str out "/bin/vs-load")] {})
          _ (doseq [f tc-inputs]
              (run! "mkdir" ["mkdir" "-p" (parent (str out "/toolchain/" f))] {})
              (run! (str "copy " f) ["cp" (str vs "/src/engine/" f) (str out "/toolchain/" f)] {}))
          _ (when-not (= tid (toolchain-id vs (str out "/toolchain/aot"))) (fail! "the shipped toolchain inputs give another toolchain id"))
          ;; 3b. the native object built here, shipped where the launcher looks first (its in-place official prebuilt,
          ;; <I>/toolchain/aot/prebuilt/<key>/<HOST>/module.so: keyed by key and host, no recipe, no cc): the first run
          ;; on this host and toolchain compiles nothing; another host or toolchain misses and compiles cache/<key>/c
          host (or (objs/host-of-object obj) (fail! (str "vs-aot --build printed " obj ", not a <host>[.<recipe8>]/module.so")))
          ob (or (read-bytes obj) (fail! (str "cannot read the native object " obj)))
          prow (objs/prebuilt-row key host ob)
          _ (run! "mkdir" ["mkdir" "-p" (parent (str out "/" (:path prow)))] {})
          _ (write! (str out "/" (:path prow)) ob)
          _ (run! "chmod" ["chmod" "755" (str out "/" (:path prow))] {})
          ;; 4. caps and libraries
          pr (proof/prove-module! wb)
          proven (set (:proven pr))
          ;; the jars were proven before anything was created (proved, above); their union must be inside the app's caps
          lrows (mapv (fn [{:keys [path bytes caps]}]
                        (let [over (remove proven caps)]
                          (when (seq over) (fail! (str path " declares " (str/join ", " (sort over)) " beyond the app module's proven caps")))
                          (write! (str out "/lib/" (base path)) bytes)
                          {:jar (str "lib/" (base path)) :sha256 (sha/hex bytes) :caps caps}))
                      proved)]
      (write! (str out "/app/META-INF/vs/caps.edn")
              (str ";; META-INF/vs/caps.edn — the capabilities app/" name ".wasm's imports prove (vs.toolchain.build-proof)\n"
                   "{:caps " (edn-set proven) "}\n"))
      (write! (str out "/INSTALL.edn")
              (str ";; INSTALL.edn — the installer's manifest (toolchain/vs-install.vs build; docs/release/INSTALLERS.md)\n"
                   "{:installer/version 2\n"
                   " :name " (pr-str name) "\n"
                   " :run [" (pr-str (str "bin/" name)) "]\n"
                   " :module " (pr-str (str "app/" name ".wasm")) "\n"
                   " :module-sha256 " (pr-str (sha/hex wb)) "\n"
                   " :names-sha256 " (pr-str (when nb (sha/hex nb))) "\n"
                   " :caps " (edn-set proven) "\n"
                   " :libs [" (str/join "\n        " (map (fn [l] (str "{:jar " (pr-str (:jar l)) " :sha256 " (pr-str (:sha256 l))
                                                                     " :caps " (edn-set (:caps l)) "}")) lrows)) "]\n"
                   " :launcher {:program \"vs-aot\" :source \"src/engine/aot/vs-aot.c\" :mode :installed-app\n"
                   "            :loader \"bin/vs-load\" :sources \"toolchain/aot\" :cache \"cache\"}\n"
                   " :toolchain-id " (pr-str tid) "\n"
                   " :key " (pr-str key) "\n"
                   " :native {:shipped \"cache/<key>/c (the universal C)\" :first-run \"tier 2: the host's cc\"\n"
                   "          :later-runs \"tier 1: cache/<key>/<host>.<recipe8>/module.so\"\n"
                   "          :prebuilt {:host " (pr-str (:host prow)) " :path " (pr-str (:path prow))
                   " :sha256 " (pr-str (:sha256 prow)) " :bytes " (:bytes prow) "\n"
                   "                     :first-run \"on this host and toolchain: the launcher's in-place prebuilt, no cc\"}}}\n"))
      (run! "tar" ["tar" "-czf" (str out ".tar.gz") "-C" (parent out) name] {})
      (println (str "vs-install: BUILT " out " · app/" name ".wasm " (count wb) " B sha256 " (sha/hex wb)
                    " · key " (subs key 0 12) " · caps " (count proven) " · libs " (count lrows) " · " out ".tar.gz · " (secs t-all)))
      0)))

;; ── check (the ship gate) ────────────────────────────────────────────────────────────────────────

(defn- check! [vs dir]
  (let [vs (abs-path vs) dir (abs-path dir)
        m (read-string (or (read-bytes (str dir "/INSTALL.edn")) (fail! (str "no " dir "/INSTALL.edn"))))
        wb (read-bytes (str dir "/" (:module m)))
        nb (read-bytes (str dir "/app/" (:name m) ".names"))
        cb (read-bytes (str dir "/app/META-INF/vs/caps.edn"))
        tid (toolchain-id vs (str dir "/toolchain/aot"))
        problems
        (vec (concat
              (cond (nil? wb) [(str (:module m) " is absent")]
                    (not= (sha/hex wb) (:module-sha256 m)) [(str (:module m) " sha256 is not INSTALL.edn's")]
                    :else
                    (let [proven (set (:proven (proof/prove-module! wb)))
                          k (key-of tid wb nb)]
                      (concat
                       (when-not (= proven (set (:caps m))) [(str (:module m) " proves caps other than INSTALL.edn's")])
                       (when-not (and cb (= proven (set (:caps (read-string cb))))) ["app/META-INF/vs/caps.edn is not the module's proven caps"]
                         )
                       (when-not (= k (:key m)) [(str "the key recomputed (" k ") is not INSTALL.edn's " (:key m))])
                       (when-not (exists? (str dir "/cache/" k "/c/BUILD")) [(str "cache/" k "/c (the universal C) is absent")])
                       ;; the shipped native object: at the launcher's lookup path for this key, its sha256 and size
                       (objs/prebuilt-problems (get-in m [:native :prebuilt]) k (fn [rel] (read-bytes (str dir "/" rel)))))))
              (when-not (= tid (:toolchain-id m)) [(str "toolchain/ gives id " tid ", not INSTALL.edn's")])
              (when-not (exists? (str dir "/bin/" (:name m))) [(str "bin/" (:name m) " (the launcher) is absent")])
              (when-not (exists? (str dir "/bin/vs-load")) ["bin/vs-load is absent"])
              (mapcat (fn [l] (let [jb (read-bytes (str dir "/" (:jar l)))]
                                (cond (nil? jb) [(str (:jar l) " is absent")]
                                      (not= (sha/hex jb) (:sha256 l)) [(str (:jar l) " sha256 is not INSTALL.edn's")]
                                      :else
                                      ;; G8: re-prove the shipped jar; its proven caps must be INSTALL.edn's and
                                      ;; within the module's proven caps
                                      (let [r (try (let [pf (release/prove-jar jb)]
                                                     (doseq [w (:warnings pf)] (println (str "vs-install: CHECK " (:jar l) ": " (:line w))))
                                                     {:caps (into #{} (mapcat identity (vals (:caps pf))))})
                                                   (catch Exception e {:error (ex-message e)}))]
                                        (cond (:error r) [(str (:jar l) " refused on re-proof: " (:error r))]
                                              (not= (:caps r) (set (:caps l))) [(str (:jar l) " re-proves caps other than INSTALL.edn's")]
                                              (seq (remove (set (:caps m)) (:caps r))) [(str (:jar l) " re-proves caps beyond the module's: "
                                                                                          (str/join ", " (sort (remove (set (:caps m)) (:caps r)))))]
                                              :else nil)))))
                      (:libs m))))]
    (if (empty? problems)
      (do (println (str "vs-install: CHECK PASS " dir " · " (:module m) " sha256 " (:module-sha256 m) " · key "
                        (subs (:key m) 0 12) " recomputed · toolchain id " (subs tid 0 12) " · caps " (count (:caps m))
                        " · libs " (count (:libs m)) " · launcher present"))
          (println (str "run: " dir "/bin/" (:name m)
                        (if (get-in m [:native :prebuilt])
                          (str "   (on " (get-in m [:native :prebuilt :host]) " with this toolchain the first run execs the shipped object; elsewhere it compiles the universal C)")
                          "   (the first run compiles the universal C natively, then it is cached)")))
          0)
      (do (doseq [x problems] (println (str "vs-install: CHECK FAIL " x))) 1))))

;; ── main ─────────────────────────────────────────────────────────────────────────────────────────

(defn- usage []
  (println "usage: vs-aot --host --inherit-env --dir /::/ <vs-install.wasm> build <vs> <app.vs> <out-dir> [--lib <jar>]… | check <vs> <dir>")
  2)

(defn- lib-args [xs]
  (loop [xs xs acc []]
    (cond (empty? xs) acc
          (and (= (first xs) "--lib") (second xs)) (recur (drop 2 xs) (conj acc (second xs)))
          :else nil)))

(defn- run [a]
  (cond
    (and (>= (count a) 4) (= (get a 0) "build") (some? (lib-args (drop 4 a))))
    (build! (get a 1) (get a 2) (get a 3) (lib-args (drop 4 a)))
    (and (= (count a) 3) (= (get a 0) "check")) (check! (get a 1) (get a 2))
    :else (usage)))

(System/exit
 (try
   (run (vec *command-line-args*))
   (catch Exception e
     (println (str "vs-install: REFUSED " (ex-message e)))
     1)))
