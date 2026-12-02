(ns vs.tool.records
  "records <verb> <args> — THE RECORDS TOOL (vs.toolchain.records), the verbs of toolchain/records.py as they are
   ported (docs/build-as-library.md §8), with records.py's arguments and its stdout byte for byte:
     records check <root> [--builder-of-record <sha>]   exit 1 when a record is stale or doubled
     records write <session-dir> <ses.out> <root> <req>=<source>[:<file>]… [--only=@<names>] [--forms] [--minter=<sha>]
                                                         the session's records into the layout (RECORDS_VANAMES: a file of
                                                         every session's rest-arm names; VS_RECORDS_MINTER the minter)
     records linkstream <root> <out-dir>                exit 1 on a refused stream (its reason on stderr, as records.py's)
     records verify <root> <artifact> <artifact.seal>   exit 1 when the artifact is not the root's sealed selection
     records seal <root> <artifact> <d<id>.rec> <builder> [closure]   <artifact>.seal; exit 1 when a record is outside
     records stream <root> <out-dir> [--session=<dir>] <name>… | @<names-file>   a program link's input
     records closure|keepset <root> <session-dir | d<id>.rec | names-file> [--out f]   THE SELECTION CLOSURE
     records restream <session-dir> <d<id>.rec> <out-dir> [stem]   the census stream as a program link's run
     records stats <root> [names…] · records layout <root> · records census <root> · records minter <root> <sha|unknown>
     records stamps <root>                              every definition's built/ stamps
     records family <root> <value|collection|none>     the records a change to that layout family re-emits
     records defdrift <root> <now-tree> <land-tree> <corpus file>…   check-artifact-freshness's records clause
     records perturb-form <file>                       the freshness gate's PERTURB_FORM self-test edit
     records evestream <root> <out-dir> [<sources-file>]  eve's vendored records as one run (a subset: the file's)
     records bundle <root> <out.bundle> <name>… | @<names-file> [--templates] [--keep-order] [--keep-drophc]
                                                         THE INSTALL's input (--keep-drophc: records.py's keyword
                                                         keep_drophc, eve's bundle in toolchain/served-stream)
   A relative path is read against $PWD, and a record's `source` against $VS_DIR, else $PWD (records.py's VSDIR is the
   tree it lives in; run it from that tree's root). Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ records.wasm check records
   Exit 0 · 1 as each verb says · 2 usage." {:vs/lang true}
  (:require [vs.toolchain.records :as records]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- starts-with? [s p] (and (>= (count s) (count p)) (= (subs s 0 (count p)) p)))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- run [a]
  (let [verb (get a 0) vs-dir (abs-path (or (System/getenv "VS_DIR") pwd))]
    (cond
      (and (= verb "check") (>= (count a) 2))
      (records/check vs-dir (abs-path (get a 1)) (when (and (> (count a) 3) (= (get a 2) "--builder-of-record")) (get a 3)))
      (and (= verb "write") (>= (count a) 4))
      (records/write vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (abs-path (get a 3))
                     (mapv (fn [p] (if (and (> (count p) 8) (= (subs p 0 8) "--only=@")) (str "--only=@" (abs-path (subs p 8))) p)) (subvec a 4))
                     (let [v (System/getenv "RECORDS_VANAMES")] (when (and v (not= v "")) (abs-path v))))
      (and (= verb "verify") (= (count a) 4))
      (records/verify vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (abs-path (get a 3)))
      (and (= verb "stream") (>= (count a) 3))
      (let [rest (subvec a 3)
            [ex rest] (if (and (seq rest) (starts-with? (first rest) "--session=")) [(abs-path (subs (first rest) 10)) (subvec rest 1)] [nil rest])
            names (if (and (seq rest) (= (.charCodeAt (first rest) 0) 64))
                    (mapv records/strip (records/text-lines (slurp (abs-path (subs (first rest) 1)))))
                    rest)]
        (records/stream vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (get a 2) names ex))
      (and (or (= verb "closure") (= verb "keepset")) (>= (count a) 3))
      (records/keepset vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (when (and (> (count a) 4) (= (get a 3) "--out")) (abs-path (get a 4))))
      (and (= verb "restream") (or (= (count a) 4) (= (count a) 5)))
      (records/restream (abs-path (get a 1)) (abs-path (get a 2)) (abs-path (get a 3)) (get a 3) (if (= (count a) 5) (get a 4) "app"))
      (and (= verb "seal") (or (= (count a) 5) (= (count a) 6)))
      (records/seal (abs-path (get a 1)) (get a 1) (abs-path (get a 2)) (get a 2) (abs-path (get a 3)) (abs-path (get a 4))
                    (when (= (count a) 6) (abs-path (get a 5))))
      (and (= verb "stats") (>= (count a) 2)) (records/stats (abs-path (get a 1)) (subvec a 2))
      (and (= verb "layout") (= (count a) 2)) (records/layout (abs-path (get a 1)))
      (and (= verb "census") (= (count a) 2)) (records/census (abs-path (get a 1)))
      (and (= verb "minter") (= (count a) 3)) (records/minter (abs-path (get a 1)) (get a 2))
      (and (= verb "linkstream") (= (count a) 3))
      (records/linkstream vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (get a 2))
      (and (= verb "stamps") (= (count a) 2))
      (records/stamps vs-dir (abs-path (get a 1)))
      (and (= verb "family") (= (count a) 3))
      (records/family (abs-path (get a 1)) (get a 2))
      (and (= verb "defdrift") (>= (count a) 4))
      (records/defdrift (abs-path (get a 1)) (abs-path (get a 2)) (abs-path (get a 3)) (subvec a 4))
      (and (= verb "perturb-form") (= (count a) 2))
      (records/perturb-form (abs-path (get a 1)))
      (and (= verb "evestream") (or (= (count a) 3) (= (count a) 4)))
      (records/evestream vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (get a 2)
                         (when (= (count a) 4) (records/name-lines (slurp (abs-path (get a 3))))))
      (and (= verb "bundle") (>= (count a) 3))
      (let [flags #{"--templates" "--keep-order" "--keep-drophc"}
            opts {:templates (some #{"--templates"} a) :keep-order (some #{"--keep-order"} a) :keep-drophc (some #{"--keep-drophc"} a)}
            a (filterv (fn [x] (not (contains? flags x))) a)
            names (cond (< (count a) 4) []
                        (= (.charCodeAt (get a 3) 0) 64) (records/name-lines (slurp (abs-path (subs (get a 3) 1))))
                        :else (subvec a 3))]
        (records/bundle vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (get a 2) names opts))
      :else
      (do (binding [*out* *err*]
            (println (str "usage: records check <root> [--builder-of-record <sha>] · records write <sdir> <ses.out> <root> <req>=<src>… · "
                          "records linkstream <root> <out-dir> · "
                          "records stamps <root> · records family <root> <family> · records bundle <root> <out> <name>…|@<file>")))
          2))))

(System/exit
 (try
   (run (vec *command-line-args*))
   (catch Exception e
     (let [code (get (ex-data e) :records/exit)]
       (if code
         (do (binding [*out* *err*] (println (ex-message e))) code)
         (throw e))))))
