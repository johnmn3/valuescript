(ns vs.cohost.report
  "What a program run as clojure.main runs one says of the throwable that ends it: its data (Throwable->map) and a spec
   error's explanation, written where the run's property vs.clj.report names. vs.main.clj/error-report makes the report of
   them, so a program carries no printer for it. The front requires this namespace into a program whose report it makes
   (vs.main.compose core-surface-text); program_runtime.vs leg!trip calls the fn kept under \" vs-uncaught\".")

(defn- spec-explanation [d ps]
  (let [v (fn [n] (when (find-ns 'clojure.spec.alpha) (some-> (resolve (symbol "clojure.spec.alpha" n)) deref)))
        x (when (get d ps) (v "explain-out"))]
    (when x
      ;; clojure.main's: the default printer is given the problems without their :in
      (with-out-str (x (if (= (v "*explain-out*") (v "explain-printer"))
                         (assoc d ps (map (fn [p] (dissoc p :in)) (get d ps)))
                         d))))))

(defn uncaught! [t]
  (flush)
  (when-let [at (System/getProperty "vs.clj.report")]
    (let [m (if (instance? Throwable t) (Throwable->map t) {:via [{:message (pr-str t)}] :trace [] :cause (pr-str t)})]
      (binding [*print-namespace-maps* false]
        (spit at (pr-str {:trace m :spec (spec-explanation (:data (last (:via m))) :clojure.spec.alpha/problems)}))))))

(vs.core/rt-var-set! " vs-uncaught" uncaught!)
