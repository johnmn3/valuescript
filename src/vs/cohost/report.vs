(ns vs.cohost.report
  "What a program run as clojure.main runs one says of the throwable that ends it: its data (Throwable->map) and a spec
   error's explanation, on stderr in a frame the front takes out (vs.main.clj/report-split) and makes clojure.main's report
   of (error-report), so a program carries no printer for it. A file cannot carry it: a run opens its working folder alone
   (VS_MESH_PREOPEN), and what names a file is inherited by every process the program starts. The front requires this
   namespace into a program whose report it makes (vs.main.compose core-surface-text); program_runtime.vs leg!trip calls
   the fn kept under \" vs-uncaught\".
   A vs. namespace's Java names are its requires' (the analyzer lowers none in it). MEASURED before (2026-12-25, `vs -M
   s.clj`): `(System/…)` and `(instance? Throwable t)` as Clojure spells them failed every program that carries
   this namespace, \"No such namespace: System\""
  (:require [clojure.string :as str]
            [vs.interop :as i]))

;; KNOWN LIMIT: a program that prints a whole frame itself as the last of its stderr and exits 1 is reported as if it had
;; thrown what the frame says. The marks are control characters, so no ordinary text is one.
(def opens "\u001evs-report\u001e")
(def closes "\u001evs-report-end\u001e\n")

(defn- spec-explanation [d ps]
  (let [v (fn [n] (when (find-ns 'clojure.spec.alpha) (some-> (resolve (symbol "clojure.spec.alpha" n)) deref)))
        x (when (get d ps) (v "explain-out"))]
    (when x
      ;; clojure.main's: the default printer is given the problems without their :in
      (with-out-str (x (if (= (v "*explain-out*") (v "explain-printer"))
                         (assoc d ps (map (fn [p] (dissoc p :in)) (get d ps)))
                         d))))))

(defn report-text
  "`t`'s data as EDN. No character of the frame's is in it, so what a program prints is never taken for part of one"
  [t]
  (let [m (if (i/instance-of? "java.lang.Throwable" t) (Throwable->map t) {:via [{:message (pr-str t)}] :trace [] :cause (pr-str t)})]
    (binding [*print-namespace-maps* false]
      (str/replace (pr-str {:trace m :spec (spec-explanation (:data (last (:via m))) :clojure.spec.alpha/problems)})
                   "\u001e" "\\u001e"))))

(defn- own-words
  "the throwable's class and message on stderr, for one whose report cannot be made, and why not: an error is
   never silent (MEASURED before, 2026-12-25: `vs -M -e '(/ 1 0)'` exited 1 with nothing on stderr)"
  [t why]
  (let [say (fn [f] (try (str (f)) (catch :default _ "?")))]
    (binding [*out* *err*]
      (println (str "Execution error: " (say (fn [] (i/class-name-of t))) ": "
                    (say (fn [] (if (i/instance-of? "java.lang.Throwable" t) (ex-message t) (pr-str t))))
                    "\n(no error report: " (say why) ")"))
      (flush))))

(defn say!
  "`t`'s report, (make t), framed on stderr; its own words when that fails"
  [make t]
  (when-let [text (try (make t) (catch :default e (own-words t (fn [] (ex-message e))) nil))]
    (binding [*out* *err*]
      (print (str opens text closes))
      (flush))))

(defn uncaught! [t]
  (flush)
  (say! report-text t))

(vs.core/rt-var-set! " vs-uncaught" uncaught!)
