(ns rvs.emulate-rule
  "emulate_rule.vs <targets.edn> <src-prefix> <bin> <tool-src> <requests.jsonl> <tree_sha.txt> [<project-root>] — writes the WorkRequests that
   vs_library (rules_vs/vs/defs.bzl) would send for every target, one JSON line each, in dependency order,
   multiplex request ids 1..n. The flags are rvs.rule's, exactly the ones defs.bzl's _vs_library_impl adds, so the
   worker sees the same requests the venue run sends. Prints the request count."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cljs.json :as json]
            [rvs.rule :as rule]))

(let [[targets prefix bin tool out pin proot] (vec *command-line-args*)
      ts (rule/vs-targets targets)
      opts {:prefix prefix :bin bin :tool tool :pin pin :proot proot}
      lines (map-indexed (fn [i t] (json/write-str (rule/request (inc i) opts t))) ts)]
  (spit out (str (str/join "\n" lines) "\n"))
  (println (str "emulate-rule: " (count ts) " WorkRequests -> " out " (order: "
                (str/join " " (map :label ts)) ")")))
