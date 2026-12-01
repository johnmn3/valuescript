;; eval-any.vs — PROTOTYPE (jolt-clj-body, 2026-12-01 3:12 AM ET; John 3:07 AM ET: a NEW `bin/vs -e` expression takes 3.5 s).
;; One module per commit (not per form): the REPL's evaluator (vs.repl.session) evaluates the form given in argv, its
;; last value printed by scripts/eval-render.vs through vs.main.read/eval-source (the -e EVAL CONTRACT). Exit 75 on an
;; evaluation error (the caller takes the compiled per-form route). Run: VSROOT=<tree> wasmtime run <threads flags>
;; -S inherit-env=y --dir /::/ --allow-precompiled eval-any.cwasm '<form>'. Compiled by the leg in 2m11s (15.6 MB wasm).
(ns eval-any
  (:require [clojure.string :as str]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]
            [vs.repl.session :as rs]))
(def t0 (System/currentTimeMillis))
(defn- prof [w] (when (System/getenv "VS_EA_PROF") (binding [*out* *err*] (println (str "eval-any " w " " (- (System/currentTimeMillis) t0) " ms")))))
(System/exit
 (let [_ (prof "start")
       [form & more] (vec *command-line-args*)
       vsroot (or (System/getenv "VSROOT") "")
       rend (fs/read-text (str vsroot "/scripts/eval-render.vs"))]
   (if (or (nil? form) (seq more) (nil? rend))
     75
     (do (rs/install! (rs/project-classpath)) (prof "installed")
         (let [out (fn [t] (print t))
               rs1 (nth (rs/eval-input (assoc (rs/new-session) :output-limit nil) "vs-e" (rd/eval-source (str form "\n") rend) out) 1)]
           (flush) (prof "evaluated")
           (if (some (fn [r] (:error r)) rs1)
             (do (binding [*out* *err*] (println (str "eval-any: " (:error (first (filter :error rs1)))))) 75)
             0))))))
