(ns f1 (:require [vs.reader :as r]))
(println "UNMARKED=" (pr-str (r/read-string "#?(:clj (+ 40 2) :default 0)" nil)))
