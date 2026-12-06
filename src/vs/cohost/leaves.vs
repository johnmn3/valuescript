(ns vs.cohost.leaves
  "The cohost adapter's leaves that ride VS's host bridge, installed at run time over the VS adapter
   (vendor/cohost/src/cohost/hosts/vs.vs installs the adapter; cohost.adapter/install! takes a whole map, so this
   namespace merges its leaves into the current one when it loads). They live here, compiled with the program, and
   not in the minted cohost family: vs.host is carried by neither the artifact nor the served closure.

   :sql-exec    java.sql (cohost.sql behind cohost.shim) over the host's SQL family: vs.host/sql-exec, the native
                host's SQLite (VS_HOST_SQL; an in-memory database by default), a Durable Object's storage.
   :http-serve  cohost.ring's server leaf over vs.http.net, the HTTP/1.x server VS writes over the host's net family
                (the native host's sockets): (serve! {:port :host} handler); handler {:method :url :headers :body} ->
                {:status :headers :body :body-as}. Labeled distances: the server runs on the calling thread and the leaf
                does not return (the bridge's loader runs one thread; see http-serve); one request a connection
                (vs.http.net answers HTTP/1.0); :stop ends nothing."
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
  "cohost's :http-serve leaf: serves `handler` on vs.http.net on the calling thread. A program reaches the host's
   sockets only on the bridge's loader (vs-aot --host), whose program is one thread (`vs run`'s mesh serves no bridge:
   src/vs/main/run.vs, build-run), so the server cannot be handed to a future: the leaf serves until the bridge closes
   and does not return. A caller that starts the server and then waits (ring-jetty's :join? false, then a deref) waits
   inside the server instead; what it serves is the same. :on-listen (fn [port]), when given, is called once the socket
   listens."
  [opts handler]
  (hnet/serve (fn [req] (->net-response (handler (->leaf-request req))))
              {:host (get opts :host "127.0.0.1")
               :port (get opts :port 0)
               :on-listen (fn [p]
                            (println (str "cohost.ring: listening on " (get opts :host "127.0.0.1") ":" p))
                            (when-let [f (:on-listen opts)] (f p)))})
  {:port (get opts :port 0)
   :stop (fn [] nil)})

(defn install!
  "merges this namespace's leaves into the installed adapter; the merged adapter"
  []
  (adapter/install! (assoc (adapter/current) :sql-exec sql-exec :http-serve http-serve)))

(install!)
