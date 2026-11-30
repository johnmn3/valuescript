(ns vs.tool.check-project-paths
  "check-project-paths — a project's deps.edn :paths are library roots on BOTH legs of `vs run` (R2 dev loop,
   docs/release/DEV-LOOP.md): the native front (vs.main.compose/project-paths) and the VS_ENGINE=wasmtime fallback
   (scripts/vs-wasm-leg project_paths, read by scripts/cljs-ns.awk mode=paths). From test/vs/main/fixtures-proj it runs
   `bin/vs run app/main.vs` with VS_LIB_ROOTS unset; app/ is no :paths entry, so proj.core (src) and proj.extra (extra)
   are reached only through the deps.edn — the program prints `project-paths 42 1`.
     vs-aot --host --inherit-env --dir /::/ check-project-paths.wasm <tree> [wasmtime] [native]
   (no leg named: both). MEASURED before (release/r2-dev-loop 29e18e65c5, 2026-11-30): the wasmtime leg answered
   `X 2 0 0 Could not locate proj/core.vs … on the library roots`.
   Exit 0 PASS · 1 FAIL · 2 usage." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as host]))

(def ^:private want "project-paths 42 1")

(defn- leg
  "runs the fixture's program on one leg: [pass? line]"
  [tree engine]
  (let [proj (str tree "/test/vs/main/fixtures-proj")
        env (cond-> {"PWD" proj "VS_LIB_ROOTS" nil}
              (= engine "wasmtime") (assoc "VS_ENGINE" "wasmtime")
              (= engine "native") (assoc "VS_ENGINE" nil))
        r (host/proc-run [(str tree "/bin/vs") "run" "app/main.vs"] {:cwd proj :env env :in :null :out :capture :err :capture})
        out (str/trim (or (:out r) ""))
        ok (and (= 0 (:exit r)) (= out want))]
    [ok (str "check-project-paths: " (if ok "PASS " "FAIL ") engine " · exit " (:exit r) " · out " (pr-str out)
             (when-not ok (str " · err " (pr-str (str/trim (or (:err r) ""))))))]))

(defn- run [a]
  (if (or (empty? a) (some (fn [e] (not (contains? #{"wasmtime" "native"} e))) (rest a)))
    (do (println "usage: check-project-paths <tree> [wasmtime] [native]") 2)
    (let [engines (if (empty? (rest a)) ["wasmtime" "native"] (vec (rest a)))
          rs (mapv (fn [e] (leg (first a) e)) engines)]
      (doseq [[_ line] rs] (println line))
      (if (every? first rs) 0 1))))

(System/exit
 (try (run (vec *command-line-args*))
      (catch Exception e (println (str "check-project-paths: ERROR " (ex-message e))) 1)))
