(ns vs.tool.manifest
  "manifest — the landed generation's manifests and the member digests they record (vs.toolchain.manifest; the same records
   as vs/scripts/the-link/write-manifest.py and member-src.py). Run compiled, with `/` preopened as `/` (absolute paths).
     manifest members <file.vs> <out>
         every name the file's top-level forms define, `<name> <digest>` (the last form of a name; its normalized text's
         sha256, 16 hex digits) — run by the driver over each corpus file at a commit, into <tree>/<file>.members
     manifest digests [--code] <tree> <names> <out>
         member-src.py's lines for the names in <names> (one a line), over <tree>, the ten corpus files at a commit
         (`<tree>/vs/src/vs/…`; a file the commit lacks is absent): `<ns/name> <sha256-16|absent|no-file> <file>` — the
         digest of the name's last defining form, with --code of its code (a defn / defn- / defmacro docstring set
         aside: undoc, the rule of the pair manifest's sourceDigests) — run by check-artifact-freshness
     manifest core --core <core.wasm> --builder <valuescript.wasm> --digests <file> --out <json>
     manifest builder --artifact <wasm> --template <cut.wasm> --template-manifest <json> --gen1 <wasm> --gen2 <wasm>
         --gen3 <wasm> --stream <gen3 stream dir> --source-commit <sha> --pair-manifest <json> --repo <dir>
         --source-tree <dir> --digests <file> --out <json>
     manifest byform --artifact <wasm> --template <cut.wasm> --template-manifest <json> --stream <stream dir>
         --source-commit <sha> --repo <dir> --source-tree <dir> --digests <file> --out <json>
         (the builder verb with no generations: the artifact was produced BY-FORM from the records tree)
   --digests holds `<path> <sha256>` for every file the manifest names, by the path given; --source-commit is a full
   commit sha and --source-tree holds the corpus files at it and their `.members`; --pair-manifest is the frozen pair's
   manifest (vs1_node.manifest.json), whose sourceDigests give the kept members' digests. Exit 0 · 1 REFUSED (the
   reason printed) · 2 usage." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.manifest :as man]
            [vs.file :as file]))

(defn- usage []
  (println "usage: manifest members <file.vs> <out> | digests [--code] <tree> <names> <out> | core --core … --builder … --digests … --out … | builder/byform --artifact … (see the namespace doc)")
  (System/exit 2))

(defn- options
  "the --key value pairs of args as a map of keywords; nil when they do not pair up or a key is not in ks"
  [args ks]
  (when (even? (count args))
    (loop [as args out {}]
      (if (empty? as)
        out
        (let [k (first as)]
          (when (and (.startsWith k "--") (contains? ks (subs k 2)))
            (recur (rest (rest as)) (assoc out (keyword (subs k 2)) (second as)))))))))

(defn- write! [out [text line]]
  (file/write-file out text)
  (println (str "wrote " out ": " line)))

(defn- refused [f]
  (try (f) (catch Exception e (println (ex-message e)) (System/exit 1))))

(let [args (vec *command-line-args*) cmd (first args) rest-args (subvec args (min 1 (count args)))]
  (cond
    (and (= cmd "members") (= (count args) 3))
    (let [src (file/read-file (nth args 1)) text (man/member-digests src)]
      (file/write-file (nth args 2) text)
      (println (str "MEMBERS: " (nth args 1) " -> " (nth args 2))))

    (and (= cmd "digests") (or (= (count args) 4) (and (= (count args) 5) (= (nth args 1) "--code"))))
    (let [code? (= (count args) 5) [tree names-file out] (subvec args (if code? 2 1))
          names (man/name-lines (file/read-file names-file))]
      (file/write-file out (man/source-digests tree names code?))
      (println (str "DIGESTS: " (count names) " names" (if code? " (code)" "") " over " tree " -> " out)))

    (= cmd "core")
    (let [o (options rest-args #{"core" "builder" "digests" "out"})]
      (when (or (nil? o) (not= (count o) 4)) (usage))
      (refused (fn [] (write! (:out o) (man/core-manifest (:core o) (:builder o) (man/digests (:digests o)))))))

    (= cmd "builder")
    (let [ks #{"artifact" "template" "template-manifest" "gen1" "gen2" "gen3" "stream" "source-commit" "pair-manifest"
               "repo" "source-tree" "digests" "out"}
          o (options rest-args ks)]
      (when (or (nil? o) (not= (count o) (count ks))) (usage))
      (refused (fn [] (write! (:out o) (man/builder-manifest o)))))

    (= cmd "byform")
    (let [ks #{"artifact" "template" "template-manifest" "stream" "source-commit"
               "repo" "source-tree" "digests" "out"}
          o (options rest-args ks)]
      (when (or (nil? o) (not= (count o) (count ks))) (usage))
      (refused (fn [] (write! (:out o) (man/builder-manifest o)))))

    :else (usage)))
