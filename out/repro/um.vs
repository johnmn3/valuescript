(ns um (:require [ulib :as u]))
(let [s (str (char 0) (char 5) (char 7) "x")]
  (println "int" (u/uleb s 2) "dbl" (u/uleb s 2.0) "via" (u/via s 1)))
