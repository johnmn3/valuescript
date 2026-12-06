;; eval-any.vs — THE -e SNAPSHOT's evaluator (aot/vs.c snap_kick, snap_run; John 3:20 AM ET 2026-12-01: "save a
;; pre-initialised evaluator per commit, so an unseen `vs -e` expression skips the ~180 ms load/init"). One module for
;; every form: the REPL's evaluator (vs.repl.session, installed on the project's classpath) and scripts/eval-render.vs,
;; defined once as user/eval-any-render (evaluating the printer's text on every call cost ~55 ms, MEASURED 3:30 AM ET).
;; vs.c runs it to eval-any-snap-point, where toolchain/eval-snap.vs's instrumentation dumps its memory and globals and
;; exits; the baked image starts after that point with the form in VS_E_FORM: it is read through vs.main.read/eval-source
;; (THE EVAL CONTRACT, as the compiled -e program is), evaluated in a fresh session, and its output printed only when no
;; result raised — exit 0. Exit 75 (a form that raised, no form, no printer) prints nothing: vs.c gives the form to the
;; compiled route, which prints the failure as it always has.
(ns eval-any
  (:require [clojure.string :as str]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]
            [vs.repl.session :as rs]))
(def rend-src (fs/read-text (str (or (System/getenv "VSROOT") "") "/scripts/eval-render.vs")))
(rs/install! (rs/project-classpath))
(defn- run-form [text out-fn] (nth (rs/eval-input (assoc (rs/new-session) :output-limit nil :no-check true) "vs-e" text out-fn) 1))
(def rend
  (when rend-src
    (let [warm (run-form (str "(def eval-any-render " rend-src ")\n" (rd/eval-source "(+ 1 1)\n" "user/eval-any-render")) (fn [t] nil))]
      (if (some (fn [r] (:error r)) warm) rend-src "user/eval-any-render"))))
(defn eval-any-snap-point [] (System/getenv "VS_EVAL_ANY_SNAP_POINT"))
(eval-any-snap-point)
(System/exit
 (let [form (or (System/getenv "VS_E_FORM") (first *command-line-args*))]
   (if (or (nil? form) (nil? rend))
     75
     (let [buf (atom [])
           rs1 (run-form (rd/eval-source (str form "\n") rend) (fn [t] (swap! buf conj t)))]
       (if (some (fn [r] (:error r)) rs1)
         75
         (do (print (apply str @buf)) (flush) 0))))))
