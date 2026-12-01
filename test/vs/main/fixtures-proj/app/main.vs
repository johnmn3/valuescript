;; toolchain/check-project-paths.vs runs this from the project directory: proj.core (src) and proj.extra (extra) are
;; found only through deps.edn :paths — app/ is no :paths entry, so the program's own directory does not reach them
(ns app.main
  (:require [proj.core :as core]
            [proj.extra :as extra]))

(println "project-paths" core/answer extra/more)
