(ns s2.main (:require [eve.core :as e] [eve.map :as m]))
(println "eve.map loaded")
(def em (m/hash-map :a 1 :b 2))
(println "eve map" (e/count em) (e/get em :a) (e/get (e/assoc em :c 3) :c))
