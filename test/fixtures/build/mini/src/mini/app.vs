(ns mini.app
  "VS-only namespace of the miniature fixture (IMPL-PLAN §4.2). Depends on mini.core."
  {:vs/lang true}
  (:require [mini.core :as core]))

(defn go
  "calls the leaf library"
  []
  (core/stamp))
