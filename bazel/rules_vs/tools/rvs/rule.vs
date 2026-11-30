(ns rvs.rule
  "rvs.rule — vs_library's argument construction (rules_vs/vs/defs.bzl _vs_library_impl) run WITHOUT Bazel: the
   same flags, in the same order, for one target of a build/targets.edn. Shared by emulate_rule.vs (WorkRequest
   lines for a worker), the determinism harness and the tests. New namespace: no records.

   opts: {:prefix <dir the target's :srcs are under> :bin <output root> :tool <worker.vs path> :pin <tree_sha.txt>
          :proot <project root, optional>}"
  {:vs/lang true}
  (:require [rvs.targets :as t]))

(defn args
  "the worker arguments vs_library passes for target t"
  [opts t]
  (let [{:keys [prefix bin tool pin proot]} opts
        o (t/out-paths bin (:label t) (:ns t))]
    (vec (concat ["--label" (:label t) "--ns" (str (:ns t)) "--unit" (name (:unit t))]
                 (mapcat (fn [s] ["--src" (str prefix "/" s) "--src-path" s]) (:srcs t))
                 (mapcat (fn [d] ["--dep-unit" (:unit (t/out-paths bin d "_"))]) (:deps t))
                 (mapcat (fn [d] ["--dep-caps" (:caps-manifest (t/out-paths bin d "_"))]) (:deps t))
                 ["--tool-src" tool "--sister-version-file" pin]
                 (if proot ["--project-root" proot] [])
                 ["--out-artifact" (:artifact o) "--out-unit" (:unit o) "--out-key" (:key o)
                  "--out-artifact-manifest" (:artifact-manifest o) "--out-caps-manifest" (:caps-manifest o)]))))

(defn request
  "the WorkRequest map vs_library's action would be sent as (multiplex id)"
  [id opts t]
  {:arguments (args opts t)
   :inputs (vec (concat (map (fn [s] {:path (str (:prefix opts) "/" s) :digest ""}) (:srcs t))
                        [{:path (:tool opts) :digest ""} {:path (:pin opts) :digest ""}]))
   :requestId id})

(defn vs-targets
  "the :vs-sister targets of a targets.edn, in dependency order"
  [path]
  (t/topo (filterv (fn [x] (some #(= % :vs) (:sisters x))) (t/read-targets path))))
