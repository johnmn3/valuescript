(ns vs.tool.bazel-parse-check
  "bazel-parse-check <root> <out> — lay out the W3-B parse-only workspaces (vs.toolchain.bazel-
   parse-check) under <out>, one per include() case, from <root>'s checked-in bazel/gen/ tree (the
   files gen.manifest lists, plus the manifest), the //:src/… sources it names and
   bazel.lock.edn; then print the exact bazel query commands the venue runs, one per line, and
   the expected target count. Writes only under <out>; runs no Bazel (Bazel is venue-only,
   JOB-QUEUE.md). Exit 0, or 1 with an ERROR line (e.g. a missing manifest: run build-starlark)."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.bazel-parse-check :as pc]
            [vs.toolchain.build-starlark :as sl]))

(defn- read-tree
  "The checked-in generated tree under root: gen.manifest and every path it lists."
  [root]
  (let [mpath sl/manifest-path
        manifest (slurp (str root "/" mpath))
        paths (keep (fn [line] (let [i (str/index-of line " ")]
                                 (when (and i (not (str/starts-with? line "#"))) (subs line (inc i)))))
                    (str/split-lines manifest))]
    (vec (sort-by first (conj (vec (map (fn [p] [p (slurp (str root "/" p))]) paths)) [mpath manifest])))))

(defn run
  [[root out]]
  (try
    (when (or (nil? root) (nil? out)) (throw (ex-info "usage: bazel-parse-check <root> <out>" {})))
    (let [tree (read-tree root)
          srcs (map (fn [p] [p (slurp (str root "/" p))]) (pc/src-paths tree))
          lock (try (slurp (str root "/bazel.lock.edn")) (catch Exception _ nil))
          files (mapcat (fn [[c label]] (pc/case-files c label tree srcs lock)) pc/include-cases)
          n (sl/write-tree! out files)]
      (println (str "bazel-parse-check: " n " files -> " out " (" (count tree) " generated, "
                    (count srcs) " sources, cases " (str/join " " (map first pc/include-cases))
                    "; expect targets=" (pc/vs-library-count tree) ")"))
      (doseq [[c label] pc/include-cases]
        (println (str "# case " c ": include(\"" label "\")"))
        (doseq [cmd (pc/commands out c)] (println cmd)))
      0)
    (catch Exception e
      (println (str "bazel-parse-check: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
