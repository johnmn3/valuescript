(ns vs.tool.check-build-gen-fresh
  "check-build-gen-fresh <root> — the freshness gate (Bazel build-out IMPL-PLAN §4.3), both halves:
   the targets half (W1-C): PASS when <root>/build/targets.edn is byte-identical to a fresh
   generation from the project's sources + bazel.vs.edn, FAIL when it differs or is missing;
   the Starlark half (W3-B): when <root>/bazel/gen/gen.manifest exists, PASS when every file of the
   Starlark tree (bazel/gen/: each package's BUILD.bazel, deps.MODULE.bazel, keys.edn — the generator's key table —, gen.manifest) is byte-identical to a
   fresh generation and no manifest-listed file has gone, FAIL naming each stale path; a root with no
   manifest has no Starlark tree yet and the half reports as not generated. Exit 0 when every half
   that applies passes, 1 otherwise."
  {:vs/lang true}
  (:require [System :as System] [vs.toolchain.build-gen :as gen]
            [vs.toolchain.build-starlark :as sl]
            [vs.toolchain.session :as session]))

(defn targets-half
  "The targets half -> true on PASS."
  [root]
  (try
    (if (gen/fresh? root)
      (do (println "check-build-gen-fresh: PASS build/targets.edn is byte-identical to a fresh generation") true)
      (do (println "check-build-gen-fresh: FAIL build/targets.edn differs from a fresh generation (or is missing)") false))
    (catch Exception e
      (println (str "check-build-gen-fresh: FAIL " (ex-message e)))
      false)))

(defn starlark-half
  "The Starlark half -> true on PASS or when root has no Starlark tree yet."
  [root]
  (try
    (if-not (session/exists? (str root "/" sl/manifest-path))
      (do (println (str "check-build-gen-fresh: starlark half not generated (no " sl/manifest-path ")")) true)
      (let [stale (sl/stale-paths root)]
        (if (empty? stale)
          (do (println "check-build-gen-fresh: PASS the Starlark tree is byte-identical to a fresh generation") true)
          (do (doseq [p stale] (println (str "check-build-gen-fresh: FAIL stale Starlark file " p))) false))))
    (catch Exception e
      (println (str "check-build-gen-fresh: FAIL starlark half: " (ex-message e)))
      false)))

(defn run
  "check-build-gen-fresh <root> -> exit code."
  [[root]]
  (let [t (targets-half root)
        s (starlark-half root)]
    (if (and t s) 0 1)))

(System/exit (run (vec *command-line-args*)))
