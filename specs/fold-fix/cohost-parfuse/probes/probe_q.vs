(ns probe-q (:require [cohost.core]))
(defn sw [n] (cohost.core/reduce + 0 (cohost.core/map inc (cohost.core/range n))))
(println "SUM" (sw 1000))
