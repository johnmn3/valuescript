(ns f3 (:require [vs.reader :as r]))
(r/set-tier-b! #{"firing.demo"} "firing.demo")
(println "SPLICED=" (pr-str (r/read-string "#?@(:clj [(+ 1 1)] :default [])" nil)))
