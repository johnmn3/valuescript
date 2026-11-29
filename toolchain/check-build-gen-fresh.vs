(ns vs.tool.check-build-gen-fresh
  "check-build-gen-fresh <root> — the freshness gate, targets half (Bazel build-out W1-C;
   IMPL-PLAN §4.3): PASS when <root>/build/targets.edn is byte-identical to a fresh generation
   from the project's sources + bazel.vs.edn, FAIL when it differs or is missing. The Starlark
   half of this gate is Wave 3's. Exit 0 PASS, 1 FAIL."
  {:vs/lang true}
  (:require [vs.toolchain.build-gen :as gen]))

(defn run
  "check-build-gen-fresh <root> -> exit code."
  [[root]]
  (try
    (if (gen/fresh? root)
      (do (println "check-build-gen-fresh: PASS build/targets.edn is byte-identical to a fresh generation") 0)
      (do (println "check-build-gen-fresh: FAIL build/targets.edn differs from a fresh generation (or is missing)") 1))
    (catch Exception e
      (println (str "check-build-gen-fresh: FAIL " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
