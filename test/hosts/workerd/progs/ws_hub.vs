(ns ws-hub
  "The `ws` family and the wrapper ops of G3 (W1-W3, H4, H2), one program on every host that serves them. Under a
   Cloudflare bundle it answers in two roles (VS_HOST): the entry Worker hands every request — a WebSocket upgrade
   included — to the object \"main\" unchanged (vs.cf.worker/forward-do!, H2), but GET /random, its own `random bytes`
   (H4); the object (and the Node host, which serves `ws` itself) is the hub:
     GET /watch?topic=T          a WebSocket upgrade, accepted with the tag T (vs.cf.worker/upgrade-websocket)
     POST /publish?topic=T       the body sent on every socket tagged T (vs.host/ws-send-tag!): answers how many
     a socket's message          \"ping\" answers \"pong\", any other text \"echo:<text>\" on that socket (on-ws-event!)
     GET /closes                 how many socket closes the program was handed (ws-close events)
     GET /random, /obj-random    16 bytes of the host's CSPRNG as hex (H4; the Worker answers /random itself)
   and, on a Durable Object only (its own storage and alarm):
     GET /kv-put?k=K&v=V[&ttl=S][&exp=T][&meta=M]   vs.cf.kv put on the object's storage, with KV's write options (W1)
     GET /kv-get?k=K             getWithMetadata as JSON {value metadata} (W2)
     GET /kv-list?prefix=P       the names a listing answers, as JSON (W1: an expired key is not listed)
     GET /arm/<ms> · /alarm-at · /disarm · /alarms   the object's own alarm set, read, removed (W3), and how many
                                 POST /__vs/alarm deliveries arrived" {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.http-server :as server]
            [vs.host :as host]
            [vs.cf.worker :as cf]
            [vs.cf.kv :as kv]
            [vs.cljs.json :as json]))

(def closes (atom 0))
(def alarms (atom 0))

(defn- text [s] {:status 200 :headers {"content-type" "text/plain"} :body (str s)})

(defn- query
  "the value of `k` in the request's query string (as written: these tests send no escapes)"
  [req k]
  (some (fn [kv] (let [[a b] (str/split kv #"=" 2)] (when (= a k) (or b ""))))
        (if (str/blank? (:query-string req)) [] (str/split (:query-string req) #"&"))))

(defn on-event
  "the program's socket events: a message answered on its socket, a close counted"
  [ev]
  (case (:ws/event ev)
    :message (host/ws-send! (:ws/id ev) (if (= "ping" (:ws/text ev)) "pong" (str "echo:" (:ws/text ev))))
    :close (swap! closes inc)
    nil))

(defn hub [req]
  (let [uri (:uri req)
        store (kv/connect nil "")]
    (cond
      (= uri "/watch") (cf/upgrade-websocket req {:tags [(or (query req "topic") "all")]})
      (= uri "/publish") (text (host/ws-send-tag! (or (query req "topic") "all") (:body req)))
      (= uri "/closes") (text (deref closes))
      (or (= uri "/random") (= uri "/obj-random")) (text (host/random-hex 16))
      (= uri "/kv-put")
      (let [ttl (query req "ttl") exp (query req "exp") meta (query req "meta")]
        (kv/put! store (query req "k") (query req "v")
                 (cond-> {}
                   ttl (assoc "expirationTtl" (parse-long ttl))
                   exp (assoc "expiration" (parse-long exp))
                   meta (assoc "metadata" {"m" meta})))
        (text "put"))
      (= uri "/kv-get")
      (let [r ((get store "getWithMetadata") (query req "k"))]
        {:status 200 :headers {"content-type" "application/json"}
         :body (json/write-str {"value" (get r ":value") "metadata" (get r ":metadata")})})
      (= uri "/kv-list")
      (let [r ((get store "list") {"prefix" (or (query req "prefix") "")})]
        {:status 200 :headers {"content-type" "application/json"}
         :body (json/write-str (mapv (fn [k] (get k ":name")) (get r ":keys")))})
      (str/starts-with? uri "/arm/") (do (cf/set-alarm! (parse-long (subs uri 5))) (text "armed"))
      (= uri "/alarm-at") (text (pr-str (cf/get-alarm)))
      (= uri "/disarm") (do (cf/delete-alarm!) (text "disarmed"))
      (= uri cf/ALARM-PATH) (text (swap! alarms inc))
      (= uri "/alarms") (text (deref alarms))
      :else {:status 404 :headers {"content-type" "text/plain"} :body (str "no route " uri)})))

(defn worker [req]
  (if (= (:uri req) "/random")
    (text (host/random-hex 16))
    (cf/forward-do! req "PROGRAM_DO" "main")))

(if (= "cloudflare-worker" (host/host-name))
  (server/serve (cf/make-handler worker))
  (do (host/on-ws-event! on-event)
      (server/serve (cf/make-handler hub))))
