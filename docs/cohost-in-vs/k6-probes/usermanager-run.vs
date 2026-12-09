;; usermanager-example acceptance run on the default core (K6): start the app on PORT (default 8080).
;; vs.cohost.leaves installs the host's leaves into cohost's adapter: :http-serve (cohost.ring under ring.adapter.jetty's
;; run-jetty) and :sql-exec. A program that serves or opens a database on the bridge requires it, as the app's JVM
;; deployment puts Jetty and sqlite-jdbc on its classpath.
(ns um-run
  (:require [vs.cohost.leaves]
            [usermanager.main :as m]))

(m/-main (or (System/getenv "PORT") "8080"))
