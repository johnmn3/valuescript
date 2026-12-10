(ns vs.tool.build-starlark
  "build-starlark <root> [--check] — the Starlark generator's CLI (Bazel build-out W3-B; the
   library is vs.toolchain.build-starlark): regenerate <root>/bazel/gen/ — one BUILD.bazel per
   package, deps.MODULE.bazel (the resolver bridges' inputs), keys.edn (the generator's key table) and gen.manifest — from the project's
   :paths and its bazel.vs.edn (through W1-C's project walk; the W1-A build_model seam), removing any other
   file under bazel/gen/ (the tree is the generator's alone); print the
   file count. With --check, write nothing: exit 0 when every generated file under <root> is
   byte-identical to a fresh generation, 1 (and one STALE line per path) when not."
  {:vs/lang true}
  (:require [System :as System] [vs.toolchain.build-starlark :as sl]))

(defn run
  "build-starlark <root> [--check] -> exit code."
  [[root & flags]]
  (try
    (if (contains? (set flags) "--check")
      (let [stale (sl/stale-paths root)]
        (if (empty? stale)
          (do (println (str "build-starlark: FRESH " root " (" sl/manifest-path ")")) 0)
          (do (doseq [p stale] (println (str "build-starlark: STALE " root "/" p))) 1)))
      (let [tree (sl/project-tree root)
            n (sl/sync-tree! root tree)]
        (println (str "build-starlark: " n " files -> " root " · tree stamp " (sl/tree-stamp tree)))
        0))
    (catch Exception e
      (println (str "build-starlark: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
