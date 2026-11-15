;; src-eval.vs — the program `vs src!` runs for --eval and update-in (scripts/vs-wasm-leg, SRC CONTRACT): src.vs with
;; the REPL evaluator (vs.src-eval) in its context. The same environment as src.vs.
(ns vs-src-eval-main
  (:require [clojure.string :as str]
            [vs.src-api :as api]
            [vs.src-cmd :as cmd]
            [vs.src-eval :as ev]))

(defn env [k] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) nil v)))

(defn context []
  {:cwd (or (env "PWD") "/")
   ;; a relative directory is the working directory's (a WASI path resolves against the preopen, /)
   :cache (let [c (env "VS_SRC_CACHE")] (if (nil? c) nil (api/abs-path (or (env "PWD") "/") c)))
   :work (let [w (env "VS_SRC_WORK")] (if (nil? w) nil (api/abs-path (or (env "PWD") "/") w)))
   :budget (let [b (env "VS_SRC_INDEX_BUDGET")] (if (nil? b) nil (api/-int b)))
   ;; VS_SRC_EVAL_ON_SAVE: a save evaluates the saved file (the launcher runs src-eval.vs for it)
   :eval-on-save (let [v (env "VS_SRC_EVAL_ON_SAVE")] (and (not (nil? v)) (not (= v "0")) (not (= v "false"))))
   :eval (ev/evaluator)
   :out (fn [s] (println s))
   :err (fn [s] (doseq [l (str/split (str s) #"\n" -1)] (print (str "\u001e" l "\n"))))})

(System/exit (cmd/run (vec *command-line-args*) (context)))
