(ns vs.tool.vs-install
  "vs-install — build an installer that ships an app precompiled to wasm (Release R5; docs/release/INSTALLERS.md).
   Run with `vs run` from the app's directory (the working directory is the program's `/`; every path below is
   relative to it):

     vs run <vs>/toolchain/vs-install.vs build <app.wasm> <out-dir> [<lib.jar> …]
         stage the installer in <out-dir> (absent or empty): app/app.wasm (and app/app.names when it stands beside
         the module), app/run.toml (the engine flags every `vs compile` module needs, read by `wasmtime run --config`),
         app/META-INF/vs/caps.edn (the capabilities the module's imports prove, vs.toolchain.build-proof/prove-module!;
         an unknown import refuses the build), lib/<jar> for each library jar (its META-INF/vs/caps.edn must be within
         the app's proven set), and INSTALL.edn (the module's sha256, the engine pin, the run argv, the native cache
         law). The runtime is copied in by the caller (`cp \"$(command -v wasmtime)\" <out-dir>/runtime/`): a WASI tool
         reads only below its working directory.
     vs run <vs>/toolchain/vs-install.vs check <dir>
         THE SHIP GATE, before the archive is made and after it is unpacked: INSTALL.edn reads; app/app.wasm's sha256 is
         the recorded one; its proven caps are app/META-INF/vs/caps.edn's; every lib jar's sha256 is the recorded one;
         runtime/wasmtime is present. Exit 0 PASS · 1 FAIL.

   The native compile is not this tool's: it is the engine's, on the user's machine, at the first run (wasmtime's
   code cache, keyed by the module bytes, the engine's commit and its configuration). A WASI tool starts no process
   (the R3 limit), so this tool writes files only. Provenance: the proof is vs.toolchain.build-proof/prove-module!, the
   jar reader vs.toolchain.build-jar/jar-caps, the digests vs.toolchain.sha256/hex, unchanged; the file helpers are
   toolchain/vs-lib.vs's. Exit 0 · 1 refused/failed · 2 usage."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.sha256 :as sha]))

(def ^:private engine {:runtime :wasmtime :version "45.0.1" :binary "runtime/wasmtime"})

;; the flags the leg's `wasmtime run` gives every compiled program (scripts/vs-wasm-leg THE INVOCATION, aot_compile)
(def ^:private run-toml
  (str "# run.toml — the engine flags a `vs compile` module needs (scripts/vs-wasm-leg: -W threads=y -W shared-memory=y\n"
       "# -W exceptions=y -W max-wasm-stack=67108864). wasmtime's code cache keys on these too: a changed flag is a new\n"
       "# native compile, never a stale hit.\n"
       "[wasm]\nthreads = true\nshared-memory = true\nexceptions = true\nmax-wasm-stack = 67108864\n"))

(def ^:private run-argv ["runtime/wasmtime" "run" "--config" "app/run.toml" "app/app.wasm"])

;; `vs run` preopens the working directory as `/`
(defn- p [rel] (str "/" rel))

(defn- read-bytes [rel] (let [r (wasi/path-read (p rel))] (if (number? r) nil r)))

(defn- stat-type [rel] (let [r (wasi/path-filestat (p rel))] (if (number? r) nil (.charCodeAt r 16))))

(defn- dir? [rel] (= 3 (stat-type rel)))

(defn- parent [rel]
  (let [i (loop [i (dec (count rel))] (cond (< i 0) -1 (= (.charCodeAt rel i) 47) i :else (recur (dec i))))]
    (if (> i 0) (subs rel 0 i) "")))

(defn- base [rel] (let [i (str/last-index-of rel "/")] (if (nil? i) rel (subs rel (inc i)))))

(defn- mkdirs! [rel]
  (when (and (> (count rel) 0) (not (dir? rel)))
    (let [q (parent rel)]
      (when (> (count q) 0) (mkdirs! q))
      (wasi/path-create-directory (p rel)))))

(defn- write! [rel s]
  (mkdirs! (parent rel))
  (let [e (wasi/path-write (p rel) s 0)]
    (when-not (= e 0) (throw (ex-info (str "cannot write " rel " (errno " e ")") {:path rel})))))

(defn- need [rel what]
  (let [b (read-bytes rel)]
    (when (nil? b) (throw (ex-info (str "no " what " (" rel ")") {:path rel})))
    b))

(defn- strip-wasm [rel] (if (str/ends-with? rel ".wasm") (subs rel 0 (- (count rel) 5)) rel))

(defn- edn-set [s] (str "#{" (str/join " " (map pr-str (sort s))) "}"))

(defn- caps-edn [proven]
  (str ";; META-INF/vs/caps.edn — the capabilities app/app.wasm's imports prove (vs.toolchain.build-proof)\n"
       "{:caps " (edn-set proven) "}\n"))

;; ── build ────────────────────────────────────────────────────────────────────────────────────────

(defn- build! [wasm out jars]
  (when (some? (read-bytes (str out "/INSTALL.edn")))
    (throw (ex-info (str out "/INSTALL.edn already exists — build into an absent or empty directory") {})))
  (let [bytes (need wasm "app module (vs compile <app.vs> -o <app.wasm> first)")
        names (read-bytes (str (strip-wasm wasm) ".names"))
        pr (proof/prove-module! bytes)
        proven (set (:proven pr))
        libs (mapv (fn [j]
                     (let [jb (need j "library jar")
                           jc (:caps (jar/jar-caps jb))
                           ;; a jar's caps.edn is {:caps {<leg> #{…}}} (build-jar/caps-manifest): the union of its legs
                           caps (if (map? jc) (into #{} (mapcat identity (vals jc))) (set jc))
                           over (remove proven caps)]
                       (when (seq over)
                         (throw (ex-info (str j " declares " (str/join ", " (sort over))
                                              " beyond the app module's proven caps") {:capability (first (sort over))})))
                       {:jar (str "lib/" (base j)) :sha256 (sha/hex jb) :caps caps :bytes jb}))
                   jars)
        digest (sha/hex bytes)]
    (write! (str out "/app/app.wasm") bytes)
    (when names (write! (str out "/app/app.names") names))
    (write! (str out "/app/run.toml") run-toml)
    (mkdirs! (str out "/runtime"))
    (write! (str out "/app/META-INF/vs/caps.edn") (caps-edn proven))
    (doseq [l libs] (write! (str out "/" (:jar l)) (:bytes l)))
    (write! (str out "/INSTALL.edn")
            (str ";; INSTALL.edn — the installer's manifest (toolchain/vs-install.vs build; docs/release/INSTALLERS.md)\n"
                 "{:installer/version 1\n"
                 " :module \"app/app.wasm\"\n"
                 " :module-sha256 " (pr-str digest) "\n"
                 " :module-bytes " (count bytes) "\n"
                 " :caps " (edn-set proven) "\n"
                 " :libs [" (str/join "\n        " (map (fn [l] (str "{:jar " (pr-str (:jar l)) " :sha256 " (pr-str (:sha256 l))
                                                                   " :caps " (edn-set (:caps l)) "}")) libs)) "]\n"
                 " :engine " (pr-str engine) "\n"
                 " :run " (pr-str run-argv) "\n"
                 " :native {:compiled-by :wasmtime-code-cache :when :first-run\n"
                 "          :cache \"$XDG_CACHE_HOME/wasmtime/modules/wasmtime-<engine commit>/<hash of module bytes + engine config>\"}}\n"))
    (println (str "vs-install: BUILT " out " · app/app.wasm " (count bytes) " B sha256 " digest
                  " · caps " (count proven) " · libs " (count libs)))
    (println (str "next: cp \"$(command -v wasmtime)\" " out "/runtime/wasmtime   (the runtime, wasmtime " (:version engine) ")"))
    0))

;; ── check (the ship gate) ────────────────────────────────────────────────────────────────────────

(defn- check! [dir]
  (let [m (read-string (need (str dir "/INSTALL.edn") "INSTALL.edn (vs-install build)"))
        wb (read-bytes (str dir "/" (:module m)))
        cb (read-bytes (str dir "/app/META-INF/vs/caps.edn"))
        problems (vec (concat
                       (cond (nil? wb) [(str (:module m) " is absent")]
                             (not= (sha/hex wb) (:module-sha256 m))
                             [(str (:module m) " sha256 " (sha/hex wb) " is not INSTALL.edn's " (:module-sha256 m))]
                             :else
                             (let [proven (set (:proven (proof/prove-module! wb)))]
                               (concat
                                (when-not (= proven (set (:caps m))) [(str (:module m) " proves caps other than INSTALL.edn's :caps")])
                                (cond (nil? cb) ["app/META-INF/vs/caps.edn is absent"]
                                      (not= proven (set (:caps (read-string cb)))) ["app/META-INF/vs/caps.edn is not the module's proven caps"]
                                      :else nil))))
                       (mapcat (fn [l] (let [jb (read-bytes (str dir "/" (:jar l)))]
                                         (cond (nil? jb) [(str (:jar l) " is absent")]
                                               (not= (sha/hex jb) (:sha256 l)) [(str (:jar l) " sha256 " (sha/hex jb) " is not INSTALL.edn's")]
                                               :else nil)))
                               (:libs m))
                       (when (nil? (stat-type (str dir "/" (:binary (:engine m)))))
                         [(str (:binary (:engine m)) " is absent (cp \"$(command -v wasmtime)\" " dir "/runtime/wasmtime)")])
                       (when (nil? (read-bytes (str dir "/app/run.toml"))) ["app/run.toml is absent"])))]
    (if (empty? problems)
      (do (println (str "vs-install: CHECK PASS " dir " · " (:module m) " sha256 " (:module-sha256 m) " · caps "
                        (count (:caps m)) " · libs " (count (:libs m)) " · runtime present"))
          (println (str "run: " dir "/" (str/join " " (map (fn [w] (if (str/includes? w "/") (str dir "/" w) w)) (:run m))) "   (the first run compiles native, then it is cached)"))
          0)
      (do (doseq [x problems] (println (str "vs-install: CHECK FAIL " x))) 1))))

;; ── main ─────────────────────────────────────────────────────────────────────────────────────────

(defn- usage []
  (println "usage: vs run <vs>/toolchain/vs-install.vs build <app.wasm> <out-dir> [<lib.jar> …] | check <dir>   (from the app's directory)")
  2)

(defn- run [a]
  (cond
    (and (>= (count a) 3) (= (get a 0) "build")) (build! (get a 1) (get a 2) (vec (drop 3 a)))
    (and (= (count a) 2) (= (get a 0) "check")) (check! (get a 1))
    :else (usage)))

(System/exit
 (try
   (run (vec *command-line-args*))
   (catch Exception e
     (let [d (ex-data e)]
       (println (str "vs-install: REFUSED " (ex-message e)
                     (when (:capability d) (str " [capability " (:capability d) "]")))))
     1)))
