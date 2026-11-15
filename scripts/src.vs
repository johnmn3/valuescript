;; src.vs — the program `vs src` / `vs src!` run (scripts/vs-wasm-leg, SRC CONTRACT): vs.src-cmd over this process's
;; arguments and environment. The launcher compiles it once into its cache and runs it with `/` preopened:
;;   PWD                 the working directory relative paths resolve against
;;   VS_SRC_CACHE        the registry's cache directory (unset: the registry lives in memory only)
;;   VS_SRC_WORK         the launcher's scratch directory (index batches: exit 100 lists the files in <work>/stale)
;;   VS_SRC_INDEX_BUDGET source bytes this process parses before handing the rest to index batches
;;   VS_SRC_EVAL_ON_SAVE a save evaluates the saved file (set, not 0 or false)
;; A line for stderr is written to stdout behind a 0x1E byte, which the launcher routes to stderr: a compiled program
;; has no stderr, and 0x01 cannot be the marker — a string that begins with it prints as a tagged value here.
(ns vs-src-main
  (:require [clojure.string :as str]
            [vs.src-api :as api]
            [vs.src-cmd :as cmd]))

(defn env [k] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) nil v)))

(defn context []
  {:cwd (or (env "PWD") "/")
   ;; a relative directory is the working directory's (a WASI path resolves against the preopen, /)
   :cache (let [c (env "VS_SRC_CACHE")] (if (nil? c) nil (api/abs-path (or (env "PWD") "/") c)))
   :work (let [w (env "VS_SRC_WORK")] (if (nil? w) nil (api/abs-path (or (env "PWD") "/") w)))
   :budget (let [b (env "VS_SRC_INDEX_BUDGET")] (if (nil? b) nil (api/-int b)))
   ;; VS_SRC_EVAL_ON_SAVE: a save evaluates the saved file (the launcher runs src-eval.vs for it)
   :eval-on-save (let [v (env "VS_SRC_EVAL_ON_SAVE")] (and (not (nil? v)) (not (= v "0")) (not (= v "false"))))
   :out (fn [s] (println s))
   :err (fn [s] (doseq [l (str/split (str s) #"\n" -1)] (print (str "\u001e" l "\n"))))})

(System/exit (cmd/run (vec *command-line-args*) (context)))
