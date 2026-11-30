(ns mini.core
  "the miniature's one .cljc library"
  (:require clojure.string
            #?(:vs [mini.vs-only :as v] :default [])))
