(ns vs.tool.check-project-paths
  "check-project-paths — a project's deps.edn :paths are library roots for `vs run` (R2 dev loop,
   docs/release/DEV-LOOP.md). From test/vs/main/fixtures-proj it runs `bin/vs run app/main.vs` with VS_LIB_ROOTS unset;
   app/ is no :paths entry, so proj.core (src) and proj.extra (extra) are reached only through the deps.edn — the
   program prints `project-paths 42 1`.
     vs-aot --host --inherit-env --dir /::/ check-project-paths.wasm <tree> [native] [wasmtime]
   (no leg named: native). native: the front (vs.main.compose/project-paths), VS_WORKERS=1 so bin/vs's run-cache fast
   path (scripts/mesh-fast, whose miss falls back to the bash leg) is not what answers. wasmtime: VS_ENGINE=wasmtime,
   scripts/vs-wasm-leg — FROZEN, its lib_roots reads no deps.edn; it answers `X 2 0 0 Could not locate proj/core.vs …`
   (exit 75) and stays red until that leg reads the project's :paths.
   Exit 0 PASS · 1 FAIL · 2 usage." {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.host :as host]))

(def ^:private want "project-paths 42 1")

(defn- leg
  "runs the fixture's program on one leg: [pass? line]"
  [tree engine]
  (let [proj (str tree "/test/vs/main/fixtures-proj")
        env (cond-> {"PWD" proj "VS_LIB_ROOTS" nil}
              (= engine "wasmtime") (assoc "VS_ENGINE" "wasmtime")
              (= engine "native") (assoc "VS_ENGINE" nil "VS_WORKERS" "1"))
        r (host/proc-run [(str tree "/bin/vs") "run" "app/main.vs"] {:cwd proj :env env :in :null :out :capture :err :capture})
        out (str/trim (or (:out r) ""))
        ok (and (= 0 (:exit r)) (= out want))]
    [ok (str "check-project-paths: " (if ok "PASS " "FAIL ") engine " · exit " (:exit r) " · out " (pr-str out)
             (when-not ok (str " · err " (pr-str (str/trim (or (:err r) ""))))))]))

(defn- run [a]
  (if (or (empty? a) (some (fn [e] (not (contains? #{"wasmtime" "native"} e))) (rest a)))
    (do (println "usage: check-project-paths <tree> [native] [wasmtime]") 2)
    (let [engines (if (empty? (rest a)) ["native"] (vec (rest a)))
          rs (mapv (fn [e] (leg (first a) e)) engines)]
      (doseq [[_ line] rs] (println line))
      (if (every? first rs) 0 1))))

(System/exit
 (try (run (vec *command-line-args*))
      (catch Exception e (println (str "check-project-paths: ERROR " (ex-message e))) 1)))
