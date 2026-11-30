(ns vs.http-server
  "vs.http-server — HTTP served over the host's HTTP family (the host owns the listener and hands each request in as an
   `http` event; vs.host next-request / respond!), the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-
   PLAN U1, row L9):
     (serve! opts handler)    eve's http-server (eve.http-server): eve's request map {:method :url :headers :body
                              :body-b64} → {:status :headers :body :body-as}; the same call on every eve host
     (serve handler)          a Ring handler (request map → response map), until the host closes its end of the bridge
     (handle-one handler req) one Ring request answered: the response map; a throw is a 500
   eve.http-server is built on vs.base.http-server; a program names this namespace, never either of them. (Was
   vs.http.server: the name now mirrors eve's.)"
  (:require [vs.base.http-server :as b]
            [eve.http-server :as e]))

(def serve! e/serve!)
(defn serve [handler] (b/serve handler))
(defn handle-one [handler req] (b/handle-one handler req))
