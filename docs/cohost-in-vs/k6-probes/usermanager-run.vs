;; usermanager-example acceptance run on the default core (K6): start the app on PORT (default 8080).
(ns um-run
  (:require [usermanager.main :as m]))

(m/-main (or (System/getenv "PORT") "8080"))
