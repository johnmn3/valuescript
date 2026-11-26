(ns vs.base.http-server
  "vs.base.http-server — a Ring handler served over the host's HTTP family (L18 C3, HOST-03). The base eve's VS
   http-server adapter (eve.http-server) and vs.cf.worker are built on; a program names vs.http-server, the public API
   (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 row L9). Was vs.http.server.

   VSv1's Node server (1b37d45e:src/vs/stdlib/http/server.js) was JavaScript around `node:http`: a request became a
   Ring request map, the handler answered {:status :headers :body}. Here the host (Node's vs-serve-node.mjs, a
   Cloudflare Worker or Durable Object wrapper) owns the transport and delivers each request it took as an `http`
   event on the program's fd 0 (vs.host); this loop is `.vs` — what a request means, calling the handler, shaping
   the answer, a throwing handler becoming a 500 — and the host's `respond` op ends the request.

   (serve handler)    blocks, answering requests until the host closes; handler: request map -> response map
   request map        {:request-method :get … :uri \"/x\" :query-string \"a=1\" :headers {\"host\" …} (names lower
                      case) :body \"…\" (UTF-8 text) :body-b64 \"…\" (base64 text of the bytes — present only when the body is not UTF-8 text,
                      then :body is \"\") :remote-addr …  :host/id <the request's id>}
   response map       {:status 200 :headers {\"content-type\" \"text/plain\"} :body \"…\"}  (or :body-b64 for bytes)" {:vs/lang true}
  (:require [vs.host :as host]))

(defn handle-one
  "answers one request map through `handler`: the response map; a throw is a 500 text/plain naming the error"
  [handler req]
  (try
    (let [r (handler req)]
      (if (map? r) r {:status 500 :headers {"content-type" "text/plain"} :body "handler returned no response map"}))
    (catch Exception e
      {:status 500 :headers {"content-type" "text/plain"} :body (str "handler threw: " (ex-message e))})))

(defn serve
  "answers requests through `handler` until the host closes its end of the bridge. Each request is a unit (L04 MF1),
   from the read of its event to its answer (vs.core/rt-unit-begin / rt-unit-end): what reading it allocated — the
   event's line, its parse, a body of any size — goes with the unit, as what answering it allocated does. The unit
   opened after the read before, and a server that read large bodies grew by them for its life (MEASURED 2026-10-26:
   the sim's blob store, ~1.8 MB a 200 KB PUT+GET, 59 MB to 593 MB over 300 pairs). What the read files for later (another family's event, an answer, a line not yet ended) goes into vs.host's
   atoms, which hold it past the unit."
  [handler]
  (loop []
    (let [m (vs.core/rt-unit-begin)
          req (try
                (host/next-request)
                (catch Exception e (vs.core/rt-unit-end m) (throw e)))]
      (if req
        (do
          (try
            (host/respond! (:host/id req) (handle-one handler req))
            (finally (vs.core/rt-unit-end m)))
          (recur))
        (vs.core/rt-unit-end m)))))
