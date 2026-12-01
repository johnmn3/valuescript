;; eval-entry.vs — THE -e ENTRY ON THE LEG: what bin/vs keeps for a warm `vs -e '<form>'` on a tree whose native front is
;; not built (a fresh clone: no spike/chicory-selfhost/aot/out), where every other `vs` is scripts/vs-wasm-leg --cli.
;;
;;   eval-entry <dir> <form>      (on wasmtime: -S inherit-env=y --dir /::/; VSROOT and PWD in the environment)
;;
;; writes into <dir>: e.vs — the program `-e` compiles: the form through vs.main.read/eval-source (the EVAL CONTRACT, the
;; port of the leg's eval_source and last_form); paths — every file that program's compile and run read, one a line, as
;; vs.main.run's -e entry keeps them (run-paths-stats): the builder, the core and its index, the form's library chain,
;; scripts/eval-render.vs (it wraps the form), and the leg and bin/vs (they compile and run it). Exit 0; else 1 with the
;; reason on stderr, and bin/vs runs the leg as before, keeping nothing — so too for a form THE REPL MODE could take
;; (VS_REPL=1, or :vs/repl in the form), whose compose this does not follow. Nothing here compiles or runs a program
;; (a WASI tool starts no process): bin/vs compiles e.vs with the leg's own `compile --aot` verb.
;; It requires vs.main.read, vs.main.compose and vs.main.fs alone (clojure.string beneath): MEASURED before, the same
;; tool requiring vs.main and vs.main.run took 12m37s to compile (load ~33), the cost of a fresh clone's first -e.
;; Provenance: John 7:06 PM ET 2026-11-30 (a fresh clone's warm `bin/vs -e "(+ 1 2 3)"`: 2.3-2.6 s on his Mac, every
;; time); John 1:58 PM ET ("That should be ms. We're not caching our compilation correctly"); coordinator 7:53 PM ET
;; broadcast (the shared gate: a fresh clone, no aot/out, no user cc, the second `vs -e` <= 50 ms; the leg frozen).

(ns eval-entry
  (:require [clojure.string :as str]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]))

(defn- fail [msg] (binding [*out* *err*] (println (str "eval-entry: " msg))) 1)

(defn- getenv [k] (let [v (System/getenv k)] (when-not (= v "") v)))

(def ^:private env-names
  ;; what the composition reads (the subset of vs.main/env-names lib-chain and the paths below consult)
  ["HOME" "XDG_CACHE_HOME" "VALUESCRIPT_PATH" "VALUESCRIPT_CORE_PATH" "VS_SOURCE_DIR" "VS_CLJ_ROOTS" "VS_CLJS_ROOTS"
   "VS_LIB_ROOTS" "VS_GIT_ROOTS" "VS_HOST_ROOTS" "VS_EVE_ROOT" "VS_EVE_STREAM_USE" "LIB_CHAIN_SKIP" "VS_REPL"])

(defn- entry [dir form]
  (let [vsroot (or (getenv "VSROOT") "")
        pwd (or (getenv "PWD") "/")
        ;; the leg's -e compiles a copy of the form whose VS_SOURCE_DIR is the form's own scratch directory
        ;; (cli_eval_form, run_program); `compile <dir>/e.vs` reads <dir> the same way
        envm (assoc (reduce (fn [m k] (if-let [v (getenv k)] (assoc m k v) m)) {} env-names) "VS_SOURCE_DIR" dir)
        ctx {:vsroot vsroot :pwd pwd :env envm :memo (atom {})}
        src (str dir "/e.vs")
        rend-path (str vsroot "/scripts/eval-render.vs")
        rend (fs/read-text rend-path)
        ;; ARTIFACT, CORE, CORE_MODULES as vs.main.build names them (artifact, core, core-modules-file)
        art (or (get envm "VALUESCRIPT_PATH") (str vsroot "/src/vs/kernel/wasm/valuescript.wasm"))
        core (or (get envm "VALUESCRIPT_CORE_PATH") (str (fs/dirname art) "/valuescript-core.wasm"))
        mods (str (if (str/ends-with? core ".wasm") (.slice core 0 (- (.-length core) 5)) core) ".modules")]
    (cond
      (= vsroot "") (fail "no VSROOT")
      (nil? rend) (fail (str "cannot read " rend-path))
      (or (= "1" (get envm "VS_REPL")) (and (not= "0" (get envm "VS_REPL")) (str/includes? form ":vs/repl")))
      (fail "THE REPL MODE could take this form: not kept")
      (not (fs/write-file src (rd/eval-source (str form "\n") rend))) (fail (str "cannot write " src))
      :else
      (let [ps (distinct (filter (fn [p] (and p (fs/file? p)))
                                 (concat [art core mods rend-path (str vsroot "/scripts/vs-wasm-leg") (str vsroot "/bin/vs")]
                                         (c/lib-chain ctx src))))]
        (if (fs/write-file (str dir "/paths") (str (str/join "\n" ps) "\n"))
          0
          (fail (str "cannot write " dir "/paths")))))))

(System/exit
 (let [[dir form & more] (vec *command-line-args*)]
   (if (or (nil? dir) (nil? form) (seq more))
     (fail "usage: eval-entry <dir> <form>")
     (entry dir form))))
