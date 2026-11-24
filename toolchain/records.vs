(ns vs.tool.records
  "records <verb> <args> — THE RECORDS TOOL (vs.toolchain.records), the verbs of toolchain/records.py as they are
   ported (docs/build-as-library.md §8), with records.py's arguments and its stdout byte for byte:
     records check <root> [--builder-of-record <sha>]   exit 1 when a record is stale or doubled
     records linkstream <root> <out-dir>                exit 1 on a refused stream (its reason on stderr, as records.py's)
     records stamps <root>                              every definition's built/ stamps
     records family <root> <value|collection|none>     the records a change to that layout family re-emits
     records evestream <root> <out-dir> [<sources-file>]  eve's vendored records as one run (a subset: the file's)
     records bundle <root> <out.bundle> <name>… | @<names-file> [--templates] [--keep-order]   THE INSTALL's input
   A relative path is read against $PWD, and a record's `source` against $VS_DIR, else $PWD (records.py's VSDIR is the
   tree it lives in; run it from that tree's root). Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ records.wasm check records
   Exit 0 · 1 as each verb says · 2 usage." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.records :as records]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- run [a]
  (let [verb (get a 0) vs-dir (abs-path (or (System/getenv "VS_DIR") pwd))]
    (cond
      (and (= verb "check") (>= (count a) 2))
      (records/check vs-dir (abs-path (get a 1)) (when (and (> (count a) 3) (= (get a 2) "--builder-of-record")) (get a 3)))
      (and (= verb "linkstream") (= (count a) 3))
      (records/linkstream vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (get a 2))
      (and (= verb "stamps") (= (count a) 2))
      (records/stamps vs-dir (abs-path (get a 1)))
      (and (= verb "family") (= (count a) 3))
      (records/family (abs-path (get a 1)) (get a 2))
      (and (= verb "evestream") (or (= (count a) 3) (= (count a) 4)))
      (records/evestream vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (get a 2)
                         (when (= (count a) 4) (filterv (fn [x] (not= x "")) (map str/trim (str/split-lines (slurp (abs-path (get a 3))))))))
      (and (= verb "bundle") (>= (count a) 3))
      (let [opts {:templates (some #{"--templates"} a) :keep-order (some #{"--keep-order"} a)}
            a (filterv (fn [x] (not (contains? #{"--templates" "--keep-order"} x))) a)
            names (cond (< (count a) 4) []
                        (= (.charCodeAt (get a 3) 0) 64)
                        (filterv (fn [x] (not= x "")) (map str/trim (str/split-lines (slurp (abs-path (subs (get a 3) 1))))))
                        :else (subvec a 3))]
        (records/bundle vs-dir (abs-path (get a 1)) (abs-path (get a 2)) (get a 2) names opts))
      :else
      (do (binding [*out* *err*]
            (println (str "usage: records check <root> [--builder-of-record <sha>] · records linkstream <root> <out-dir> · "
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
