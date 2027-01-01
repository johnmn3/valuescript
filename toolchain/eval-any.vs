;; eval-any.vs — THE -e SNAPSHOT's evaluator (aot/vs.c snap_kick, snap_run; John 3:20 AM ET 2026-12-01: "save a
;; pre-initialised evaluator per commit, so an unseen `vs -e` expression skips the ~180 ms load/init"). One module for
;; every form: the REPL's evaluator (vs.repl.session, installed on the project's classpath) and scripts/eval-render.vs,
;; defined once as user/eval-any-render (evaluating the printer's text on every call cost ~55 ms, MEASURED 3:30 AM ET).
;; vs.c runs it to eval-any-snap-point, where toolchain/eval-snap.vs's instrumentation dumps its memory and globals and
;; exits; the baked image starts after that point with the form in VS_E_FORM: it is read through vs.main.read/eval-source
;; (THE EVAL CONTRACT, as the compiled -e program is) and evaluated in a fresh session, exit 0. A form that is refused or
;; raises ends the run in the compiled program's words and exit code; one that needs what this evaluator has not got is handed
;; on, and the launcher shows nothing of that run (src/vs/repl/line.vs). Exit 75 with nothing said: no form, no printer.
(ns eval-any
  (:require [clojure.string :as str]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]
            [vs.repl.classes :as classes]
            [vs.repl.eval :as ev]
            [vs.repl.line :as line]
            [vs.repl.session :as rs]))
(def rend-src (fs/read-text (str (or (System/getenv "VSROOT") "") "/scripts/eval-render.vs")))
;; THE IMAGE HOLDS NO WORKING DIRECTORY (John 2026-12-07: the pack's evaluator is the one a fresh install runs, from any
;; directory). The vocabulary is installed before the snap point; the classpath — the working directory's project
;; (rs/project-classpath: VS_REPL_ROOT, else PWD, read as deps.edn) — is read after it, at the run, from the run's own
;; environment. Nothing before the snap point requires a namespace (the printer's warm-up is core only), and
;; rs/classpath is read only when a require resolves (session.vs: ns->path's lookup).
(rs/install! [])
(ev/carry! classes/carried classes/statics)
(line/note-classes! (or (System/getenv "VSROOT") ""))
(defn- run-form [text out-fn] (nth (rs/eval-input (assoc (rs/new-session) :output-limit nil :no-check true) "vs-e" text out-fn) 1))
(def rend
  (when rend-src
    (let [warm (run-form (str "(def eval-any-render " rend-src ")\n" (rd/eval-source "(+ 1 1)\n" "user/eval-any-render")) (fn [t] nil))]
      (if (some (fn [r] (:error r)) warm) rend-src "user/eval-any-render"))))
(defn eval-any-snap-point [] (System/getenv "VS_EVAL_ANY_SNAP_POINT"))
(eval-any-snap-point)
(reset! rs/classpath (rs/project-classpath))
(System/exit
 (let [form (or (System/getenv "VS_E_FORM") (first *command-line-args*))]
   (if (or (nil? form) (nil? rend))
     75
     (let [text (str form "\n")
           src (rd/eval-source text rend)
           v (line/run! src)]
       ;; a line whose last form is a tagged literal is left as it is (rd/eval-source): MEASURED before (2026-12-25),
       ;; `vs -e '#inst "2020-01-01"'` and `#uuid "…"` printed nothing, exit 0
       (when (= src text) (println ((get @ev/globals "user/eval-any-render") v)))
       0))))
