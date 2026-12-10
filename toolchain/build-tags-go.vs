(ns vs.tool.build-tags-go
  "build-tags-go --label <L> --table <build_tags_go.edn> --out <caps.edn> [--dep <import-path> <dep caps.edn>]…
   [--fail-on-findings] <src.go> … — the Go Layer-1 tagger as a build action (IMPL-PLAN §3.6; W4-C; the
   glojure_library rule's _GlojureTags action). Writes the target's inferred caps, §3.1 budget-map shape, as
   canonical-ish EDN: {:label :leg :caps {<leg> #{…}} :findings [{:finding :package :site} …]}. Each --dep is an
   in-graph Go package (an @go generated target, or another glojure_library) and the caps.edn its own action
   wrote; its inferred set joins this target's (not a table gap). Findings are printed as FINDING lines; with
   --fail-on-findings they fail the action (exit 1) after the file is written. Paths are cwd-relative."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.build-model :as bm]
            [vs.toolchain.build-tags-go :as tg]))

(defn- parse [args]
  (loop [xs args o {:deps [] :srcs []}]
    (if (empty? xs)
      o
      (let [a (first xs)]
        (case a
          "--label" (recur (drop 2 xs) (assoc o :label (second xs)))
          "--table" (recur (drop 2 xs) (assoc o :table (second xs)))
          "--out" (recur (drop 2 xs) (assoc o :out (second xs)))
          "--dep" (recur (drop 3 xs) (update o :deps conj [(second xs) (nth xs 2)]))
          "--fail-on-findings" (recur (rest xs) (assoc o :fail true))
          (recur (rest xs) (update o :srcs conj a)))))))

(defn run [args]
  (try
    (let [{:keys [label table out deps srcs fail]} (parse args)
          _ (when (or (nil? label) (nil? out) (empty? srcs))
              (throw (ex-info "usage: build-tags-go --label L --table T --out O [--dep P F]… [--fail-on-findings] src.go…" {})))
          t (if table (tg/read-table (slurp table)) (tg/load-table))
          leg (:leg t)
          dep-caps (into {} (map (fn [[p f]] [p (get-in (vs.core/read-string (slurp f)) [:caps leg])]) deps))
          r (tg/tag-target t label (mapv (fn [f] {:file f :text (slurp f)}) srcs) {:deps dep-caps})]
      (spit out (str ";; build-tags-go — Layer-1 inferred caps (IMPL-PLAN §3.6), generated; do not edit\n"
                     (bm/render-edn {:label label :leg leg :caps (:caps r)
                                     :findings (mapv (fn [f] (dissoc f :reason)) (:findings r))})
                     "\n"))
      (doseq [f (:findings r)]
        (println (str "build-tags-go: FINDING " (name (:finding f)) " " (:package f) " at "
                      (:file (:site f)) ":" (:line (:site f)) " — " (:reason f))))
      (println (str "build-tags-go: " label " leg " leg " inferred " (count (get-in r [:caps leg]))
                    " findings " (count (:findings r))))
      (if (and fail (seq (:findings r))) 1 0))
    (catch Exception e
      (println (str "build-tags-go: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
