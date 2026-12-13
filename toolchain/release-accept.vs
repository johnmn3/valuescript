(ns vs.tool.release-accept
  "release-accept — the release acceptance check: on a fresh clone <tree>, with empty caches, in order

       1  bin/vs hydrate
       2  the first `vs -e '(+ 1 2)'` right after hydrate (target <= 50 ms)
       3  a never-seen expression on the now-warm engine (a nonce constant, made per run)
       4  bin/vs release check
       5  vs-install greet-app with acme.greet.jar (5a), then the installed app run with a PATH that has no cc, gcc or
          clang (5b)

   and prints ONE table: step, time, target, verdict (vs.toolchain.release-accept). Exit 0 only when every row PASSes.

       vs-aot --host --inherit-env --dir /::/ release-accept.wasm <tree> [--keep] [--installer DIR] [--cap SECONDS] [--warmup-cap SECONDS] [--steps 2,5b]

   Its own XDG_CACHE_HOME, VS_RELEASE_STORE, TMPDIR and GITLIBS live in a temp dir it creates (mktemp -d; removed at the
   end unless --keep), so no cache of the host counts. Every command runs under `timeout <cap>` (default 180 s): a step
   that runs longer FAILS, naming the cap; only the hydrate step (cold, once a machine) gets --warmup-cap (default 900 s). Targets are only those a source states (see the check-in that landed this tool);
   a step with none says 'no target found'.

   greet-app: the example is not in the valuescript repo — it is docs/release/LIBRARIES.md's app (deps.edn naming
   acme/greet at johnmn3/vs-lib-demo, the pinned sha; src/app/main.vs printing (g/greeting \"VS\")); the tool writes it,
   lets `clojure -Spath` fetch the pinned sha into the temp GITLIBS, and builds with that checkout's jar/acme.greet.jar.
   --installer DIR skips the build (5a) and runs 5b on a copy of an already unpacked installer, labelled so in the row.
   Needs the host's :proc family (the native host, vs-aot --host), clojure, git, tar, ln and /usr/bin/timeout."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.toolchain.release-accept :as ra]
            [java.lang.System :as System]))

(def timeout-bin "/usr/bin/timeout")

(defn- now-ms [] (System/currentTimeMillis))

(defn- clip [s n] (let [s (str s)] (if (> (count s) n) (str "…" (subs s (- (count s) n))) s)))

(defn- run
  "argv under the cap: {:exit :out :err :ms :timed-out}"
  [argv cap opts]
  (let [t0 (now-ms)
        r (host/proc-run (into [timeout-bin (str cap)] argv) (merge {:in :null :out :capture :err :capture} opts))]
    {:exit (:exit r) :out (str (:out r)) :err (str (:err r)) :ms (- (now-ms) t0) :timed-out (= 124 (:exit r))}))

(defn- note [label r cap]
  (println (str "  " (if (= 0 (:exit r)) "ok  " "FAIL") "  " label "  (" (ra/fmt-ms (:ms r)) ", exit " (:exit r) ")"))
  (when (:timed-out r) (println (str "        over the " cap " s cap (timeout 124)")))
  (when-not (= 0 (:exit r))
    (println (str "        stdout: " (clip (:out r) 500)))
    (println (str "        stderr: " (clip (:err r) 500)))))

(defn- sh! [argv] (host/proc-run argv {:in :null :out :capture :err :capture}))

(defn- nocc-path
  "a PATH made of the host's PATH directories with every C compiler name left out: a directory holding none is kept; one
   that holds some is shadowed by a directory of symlinks to the rest"
  [tmp]
  (let [dirs (str/split (or (System/getenv "PATH") "") #":")
        out (doall
             (map-indexed
              (fn [i d]
                (let [r (sh! ["ls" "-1" d])]
                  (when (= 0 (:exit r))
                    (let [names (remove str/blank? (str/split-lines (str (:out r))))
                          hits (filter ra/cc-name? names)]
                      (if (empty? hits)
                        d
                        (let [sd (str tmp "/nocc/" i)]
                          (sh! ["mkdir" "-p" sd])
                          (sh! (into ["ln" "-s" "-f" "-t" sd] (map (fn [n] (str d "/" n)) (remove ra/cc-name? names))))
                          sd))))))
              dirs))]
    (str/join ":" (remove nil? out))))

(def app-main "(ns app.main\n  (:require [acme.greet :as g]))\n\n(println (g/greeting \"VS\"))\n")

(defn- deps-edn [url sha]
  (str "{:paths [\"src\"]\n :deps {acme/greet {:git/url \"" url "\"\n                    :git/sha \"" sha "\"}}}\n"))

(defn- step5a
  "build the installer and unpack it: {:ok :ms :label}"
  [tree tmp env o]
  (let [app (str tmp "/app")
        inst (str tmp "/installer/greet-app")
        I (str tmp "/I")
        t0 (now-ms)
        aenv (merge env {"PWD" app})
        steps [["write the app (deps.edn + src/app/main.vs)"
                (fn [] (sh! ["mkdir" "-p" (str app "/src/app")])
                  (spit (str app "/deps.edn") (deps-edn (:lib-url o) (:lib-sha o)))
                  (spit (str app "/src/app/main.vs") app-main)
                  {:exit 0 :out "" :err "" :ms 0})]
               ["clojure -Spath (fetches acme/greet at the pinned sha)"
                (fn [] (run ["clojure" "-Spath"] (ra/cap-for o :clojure-path) {:cwd app :env aenv}))]
               ["vs compile toolchain/vs-install.vs"
                (fn [] (run [(str tree "/bin/vs") "compile" (str tree "/toolchain/vs-install.vs") "-o" (str tmp "/vs-install.wasm")]
                            (ra/cap-for o :install-compile) {:cwd tree :env (assoc env "VS_ENGINE" "wasmtime")}))]
               ["vs-install build"
                (fn [] (sh! ["mkdir" "-p" (str tmp "/installer")])
                  (run [(str tree "/src/engine/aot/out/vs-aot") "--host" "--inherit-env" "--dir" "/::/" (str tmp "/vs-install.wasm")
                        "build" tree "src/app/main.vs" inst
                        "--lib" (str tmp "/gitlibs/libs/acme/greet/" (:lib-sha o) "/jar/acme.greet.jar")]
                       (ra/cap-for o :install-build) {:cwd app :env aenv}))]
               ["vs-install check (the ship gate)"
                (fn [] (run [(str tree "/src/engine/aot/out/vs-aot") "--host" "--inherit-env" "--dir" "/::/" (str tmp "/vs-install.wasm")
                             "check" tree inst]
                            (ra/cap-for o :install-check) {:cwd app :env aenv}))]
               ["unpack greet-app.tar.gz"
                (fn [] (sh! ["mkdir" "-p" I])
                  (run ["tar" "-xzf" (str inst ".tar.gz") "-C" I "--strip-components=1"] (ra/cap-for o :unpack) {:cwd tmp :env env}))]]
        ok (loop [ss steps]
             (if (empty? ss)
               true
               (let [[label f] (first ss) r (f)]
                 (note (str "5a " label) r (:cap o))
                 (if (= 0 (:exit r)) (recur (rest ss)) false))))]
    {:ok ok :ms (- (now-ms) t0)}))

(defn- step5a-prebuilt [tmp env dir o]
  (let [t0 (now-ms)
        r (run ["cp" "-R" dir (str tmp "/I")] (ra/cap-for o :unpack) {:env env})]
    (note (str "5a copy the prebuilt installer " dir) r (:cap o))
    {:ok (= 0 (:exit r)) :ms (- (now-ms) t0)}))

(defn- step5b
  "run the installed app with a PATH that has no C compiler"
  [tmp env o]
  (let [cap (ra/cap-for o :run-app)
        I (str tmp "/I")
        p (nocc-path tmp)
        proof (host/proc-run ["/bin/sh" "-c" "for c in cc gcc clang; do command -v $c && exit 1; done; exit 0"]
                             {:env {"PATH" p} :in :null :out :capture :err :capture})
        t0 (now-ms)
        r (if (= 0 (:exit proof))
            (run [(str I "/bin/greet-app")] cap {:cwd I :env (assoc env "PATH" p)})
            {:exit 97 :out "" :err (str "cc is still on the PATH: " (:out proof)) :ms 0 :timed-out false})]
    (note (str "5b run $I/bin/greet-app, PATH without cc/gcc/clang (" (count (str/split p #":")) " dirs)") r cap)
    {:ok (and (= 0 (:exit r)) (= "Hello, VS!" (str/trim (:out r)))) :ms (:ms r)}))

(def prepare-argv
  "the untimed call that fetches the pinned engine and runs the install's prepare step when step 1 (hydrate) is not run"
  ["--version"])

(defn- run-all [tree tmp o]
  (let [env {"XDG_CACHE_HOME" (str tmp "/cache") "VS_RELEASE_STORE" (str tmp "/store") "TMPDIR" (str tmp "/tmp")
             "GITLIBS" (str tmp "/gitlibs") "VS_AOT_JOBS" "1"}
        vs (str tree "/bin/vs")
        opts {:cwd tree :env env}
        pl (set (ra/plan o))
        nonce (+ 100000000 (rem (now-ms) 900000000))
        n (ra/nonce-expr nonce)
        row (fn [step ok ms target] {:step step :ok ok :ms ms :target-ms target})
        s1 (when (pl "1")
             (let [cap (ra/cap-for o :hydrate) r (run [vs "hydrate"] cap opts)]
               (note "1 bin/vs hydrate" r cap)
               (row "1 bin/vs hydrate" (= 0 (:exit r)) (:ms r) nil)))
        _ (when (and (pl "2") (not (pl "1")))
            (let [cap (ra/cap-for o :prepare) r (run (into [vs] prepare-argv) cap opts)]
              (note (str "0 untimed: bin/vs " (str/join " " prepare-argv) " (the engine fetch and the install's prepare step; no hydrate)") r cap)))
        s2 (when (pl "2")
             (let [cap (ra/cap-for o :first-e) r (run [vs "-e" "(+ 1 2)"] cap opts)]
               (note "2 vs -e '(+ 1 2)'" r cap)
               (row (str "2 first vs -e '(+ 1 2)' after " (if (pl "1") "hydrate" "prepare, no hydrate"))
                    (and (= 0 (:exit r)) (= "3" (str/trim (:out r)))) (:ms r) 50)))
        s3 (when (pl "3")
             (let [cap (ra/cap-for o :never-seen-e) r (run [vs "-e" (:form n)] cap opts)]
               (note (str "3 vs -e '" (:form n) "'") r cap)
               (row (str "3 never-seen vs -e (nonce " nonce ")")
                    (and (= 0 (:exit r)) (= (:expect n) (str/trim (:out r)))) (:ms r) nil)))
        s4 (when (pl "4")
             (let [cap (ra/cap-for o :release-check) r (run [vs "release" "check"] cap opts)]
               (note "4 bin/vs release check" r cap)
               (row "4 bin/vs release check" (= 0 (:exit r)) (:ms r) nil)))
        a (when (pl "5a") (if (:installer o) (step5a-prebuilt tmp env (:installer o) o) (step5a tree tmp env o)))
        s5a (when a
              (row (if (:installer o) "5a vs-install greet-app (PREBUILT installer, not built here)" "5a vs-install greet-app + acme.greet.jar")
                   (:ok a) (:ms a) nil))
        b (when (pl "5b") (if (:ok a) (step5b tmp env o) {:ok false :ms 0}))
        s5b (when b (row "5b run greet-app, PATH without cc/gcc/clang" (:ok b) (:ms b) nil))]
    (vec (remove nil? [s1 s2 s3 s4 s5a s5b]))))

(defn main [args]
  (let [o (ra/parse-args args)]
    (if (:error o)
      (do (println (:error o)) 2)
      (let [tree (:root o)
            mk (sh! ["mktemp" "-d" "-t" "release-accept.XXXXXX"])
            tmp (str/trim (str (:out mk)))]
        (if (not= 0 (:exit mk))
          (do (println "cannot create a temp dir (mktemp -d)") 2)
          (do
            (println (str "release-accept: tree " tree ", scratch " tmp ", cap " (:cap o) " s, hydrate warm-up cap " (:warmup-cap o) " s"))
            (sh! ["mkdir" "-p" (str tmp "/cache") (str tmp "/tmp") (str tmp "/store")])
            (let [rows (run-all tree tmp o)]
              (println)
              (println (ra/table rows))
              (if (:keep o) (println (str "kept: " tmp)) (sh! ["rm" "-rf" tmp]))
              (if (ra/all-pass? rows) 0 1))))))))

(System/exit (main (vec *command-line-args*)))
