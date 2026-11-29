(ns rvs.deps-render
  "deps_render.vs <basis.edn> <cli-version> <out-dir> <cwd-abs> — the @deps bridge's renderer CLI over rvs.deps: writes
   maven.lock.edn, deps_lock.json and deps.BUILD.bazel into <out-dir>, byte-stable (rvs.deps has the formats)."
  {:vs/lang true}
  (:require [rvs.deps :as d]
            [rvs.spec-keys :as k]))

(let [[basis-p cli out root] (vec *command-line-args*)
      basis (read-string (slurp basis-p))
      arts (d/artifacts basis root)
      lock (d/render-lock-edn arts cli)
      ld (k/sha lock)]
  (spit (str out "/maven.lock.edn") lock)
  (spit (str out "/deps_lock.json") (d/render-json arts ld))
  (spit (str out "/deps.BUILD.bazel") (d/render-build arts ld))
  (println (str "deps-render: " (count arts) " artifacts (" (count (filter :direct arts)) " direct) -> " out
                " · maven.lock.edn sha256 " ld))
  (doseq [a arts] (println (str "  " (:name a) " " (:lib a) ":" (:version a) " sha256 " (:sha256 a)))))
