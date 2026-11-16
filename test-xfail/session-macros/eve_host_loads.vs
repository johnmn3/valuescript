(ns eh.main (:require [eve.host :as h]))
(println "loaded" (h/alength (h/int-array 3)))
