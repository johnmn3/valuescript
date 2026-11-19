;; A defonce is a value def a macro reads at expansion time (EVE-IN-LANDING-PLAN D5; analyzer.vs ses-load-now?): eve's
;; type macros keep their registries in defonce atoms. MEASURED before: the var read as a fn at macro time
;; (`E … #object[fn]` at the swap!).
(ns sem.once1)
(defonce reg (atom {}))
(defonce n 41)
(defmacro put! [k] (swap! reg assoc k (inc n)) (pr-str @reg))
(println "SEM" (put! :a))
(defonce f (fn [x] (* 2 x)))
(defmacro twice [x] (f x))
(println "SEM" (twice 21) (fn? f))
(defonce reg (atom :second))
(defmacro again [] (pr-str @reg))
(println "SEM" (again))
