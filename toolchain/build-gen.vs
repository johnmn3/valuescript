(ns vs.tool.build-gen
  "build-gen <root> [--check] — the target generator's CLI (Bazel build-out W1-C; the library is
   vs.toolchain.build-gen): regenerate <root>/build/targets.edn from the project's :paths and its
   bazel.vs.edn overrides, digest-stamped with the census and bazel.vs.edn digests it was
   generated from; print the target count. With --check, write nothing: exit 0 when the checked-in
   build/targets.edn is byte-identical to a fresh generation, 1 (and a STALE line) when not.
   An override naming an unseen target is an error, exit 1."
  {:vs/lang true}
  (:require [System :as System] [vs.toolchain.build-gen :as gen]))

(defn run
  "build-gen <root> [--check] -> exit code."
  [[root & flags]]
  (try
    (if (contains? (set flags) "--check")
      (if (gen/fresh? root)
        (do (println (str "build-gen: FRESH " root "/build/targets.edn")) 0)
        (do (println (str "build-gen: STALE " root "/build/targets.edn")) 1))
      (let [g (gen/generate-project root)
            text (gen/render-targets (:targets g) {:census (:census-digest g)
                                                   :bazel-vs-edn (:bazel-digest g)})]
        (spit (str root "/build/targets.edn") text)
        (println (str "build-gen: " (count (:targets g)) " targets -> " root "/build/targets.edn"))
        0))
    (catch Exception e
      (println (str "build-gen: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
