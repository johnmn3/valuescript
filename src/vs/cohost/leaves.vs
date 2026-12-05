(ns vs.cohost.leaves
  "The cohost adapter's leaves that ride VS's host bridge, installed at run time over the VS adapter
   (vendor/cohost/src/cohost/hosts/vs.vs installs the adapter; cohost.adapter/install! takes a whole map, so this
   namespace merges its leaves into the current one when it loads). They live here, compiled with the program, and
   not in the minted cohost family: vs.host is carried by neither the artifact nor the served closure.

   :sql-exec    java.sql (cohost.sql behind cohost.shim) over the host's SQL family: vs.host/sql-exec, the native
                host's SQLite (VS_HOST_SQL; an in-memory database by default), a Durable Object's storage.
   :http-serve  cohost.ring's server leaf over vs.http.net, the HTTP/1.x server VS writes over the host's net family
                (the native host's sockets): (serve! {:port :host} handler) -> {:port :stop}; handler
                {:method :url :headers :body} -> {:status :headers :body :body-as}. The server runs on its own thread
                (a future), so the leaf answers once the socket listens, as eve.http-server/serve! does. Labeled
                distances, each vs.http.net's today: one request a connection (HTTP/1.0 answers); :stop ends nothing
                (the server serves until the bridge closes)."
  (:require [cohost.adapter :as adapter]
            [vs.host :as host]
            [vs.http.net :as hnet]
            [vs.base.net.bytes :as b]
            [clojure.string :as str]))

(defn sql-exec
  "one statement over the host's database with positional `params`: its rows, each a map {column value}"
  [text params]
  (host/sql-exec text (vec params)))

(defn- ->leaf-request
  "vs.http.net's request map as the leaf's handler takes it"
  [req]
  (let [qs (:query-string req)
        body (:body req)]
    {:method (str/upper-case (name (:request-method req)))
     :url (str (:uri req) (when qs (str "?" qs)))
     :headers (:headers req)
     :body (if (nil? body) "" body)}))

(defn- ->net-response
  "the leaf handler's answer as vs.http.net writes it: a :b64 body decoded to its bytes"
  [resp]
  (let [body (:body resp "")]
    {:status (:status resp 200)
     :headers (vec (map (fn [[k v]] [(str k) (str v)]) (:headers resp)))
     :body (if (= :b64 (:body-as resp)) (b/from-b64 body) (str body))}))

(defn http-serve
  "cohost's :http-serve leaf: serves `handler` on vs.http.net from a thread of its own; {:port :stop} once listening"
  [opts handler]
  (let [port (promise)]
    (future
      (hnet/serve (fn [req] (->net-response (handler (->leaf-request req))))
                  {:host (get opts :host "127.0.0.1")
                   :port (get opts :port 0)
                   :on-listen (fn [p] (deliver port p))}))
    {:port (deref port)
     :stop (fn [] nil)}))

(defn install!
  "merges this namespace's leaves into the installed adapter; the merged adapter"
  []
  (adapter/install! (assoc (adapter/current) :sql-exec sql-exec :http-serve http-serve)))

(install!)
