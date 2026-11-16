(ns f2 (:require [vs.reader :as r]))
(r/set-tier-b! #{"firing.demo"} "firing.demo")
(println "MARKED=" (pr-str (r/read-string "#?(:clj (+ 40 2) :default 0)" nil)))
