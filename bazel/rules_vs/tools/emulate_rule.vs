(ns rvs.emulate-rule
  "emulate_rule.vs <targets.edn> <src-prefix> <bin> <tool-src> <requests.jsonl> <tree_sha.txt> [<project-root>] — writes the WorkRequests that
   vs_library (rules_vs/vs/defs.bzl) would send for every target, one JSON line each, in dependency order,
   multiplex request ids 1..n. This is the rule's argument construction run WITHOUT Bazel (the hold: no Bazel on
   this box); the flags are exactly the ones defs.bzl's _vs_library_impl adds, so the worker sees the same requests
   the venue run will send. Prints the request count."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cljs.json :as json]
            [rvs.targets :as t]))

(defn request [id prefix bin tool pin proot t]
  (let [o (t/out-paths bin (:label t) (:ns t))
        args (concat ["--label" (:label t) "--ns" (str (:ns t)) "--unit" (name (:unit t))]
                     (mapcat (fn [s] ["--src" (str prefix "/" s) "--src-path" s]) (:srcs t))
                     (mapcat (fn [d] ["--dep-unit" (:unit (t/out-paths bin d "_"))]) (:deps t))
                     ["--tool-src" tool
                      "--sister-version-file" pin]
                     (if proot ["--project-root" proot] [])
                     ["--out-artifact" (:artifact o) "--out-unit" (:unit o) "--out-key" (:key o)
                      "--out-artifact-manifest" (:artifact-manifest o) "--out-caps-manifest" (:caps-manifest o)])]
    {:arguments (vec args)
     :inputs (vec (concat (map (fn [s] {:path (str prefix "/" s) :digest ""}) (:srcs t))
                          [{:path tool :digest ""} {:path pin :digest ""}]))
     :requestId id}))

(let [[targets prefix bin tool out pin proot] (vec *command-line-args*)
      ts (t/topo (filterv (fn [t] (some #(= % :vs) (:sisters t))) (t/read-targets targets)))
      lines (map-indexed (fn [i t] (json/write-str (request (inc i) prefix bin tool pin proot t))) ts)]
  (spit out (str (str/join "\n" lines) "\n"))
  (println (str "emulate-rule: " (count ts) " WorkRequests -> " out " (order: "
                (str/join " " (map :label ts)) ")")))
