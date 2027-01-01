(ns vs.cf.worker
  "vs.cf.worker — the Cloudflare Worker adapter for vs.http-server, through the host bridge (L18 C10; vs.host). A Worker
   or Durable Object wrapper (vs/hosts/cloudflare/) turns each Request into an `http` event and each `respond` op into
   the Response, so a handler here takes a Ring request map and returns a Ring response map, exactly as on Node:
   `(serve ring-handler)` is the Worker's `export default { fetch }`.

   In-language, so they run on every host: the response shaping (ring->response-plan: status, headers, the
   content-type defaults, how the body goes out), the Durable Object request shaping (do-request, do-url, url-encode)
   and reply relay (do-reply->ring), the error mapping (a throw maps to its data :status, else 500), and the JSON body
   readers. The platform calls are vs.host ops: fetch-do / fetch-do-ring are the `do` family, one blocking call each
   (the wrapper suspends the program until the object answers). A WebSocket upgrade is the `ws` family's
   (upgrade-websocket, where the host announces it: a Durable Object, Node), and forward-do! hands a request to an
   object unchanged, so the object's 101 and socket reach the client through the Worker; where no host serves `ws`,
   upgrade-websocket throws a 501. forward-socket! answers an upgrade with another service's socket, one way, and
   forward-url! a request with what a URL answers: a relay whose program decides and never holds the answer.

   SHAPES. A request is {:request-method :uri :query-string :headers {lower-case names} :body text :host/id …}; the
   Worker's bindings are not data — a handler reads a var or secret with System/getenv and a namespace through
   vs.cf.kv. A response is {:status :headers :body}: a string goes out as text, a map / vector / seq / set as JSON.

   No route of this module serves blobs: blobs go direct to object storage, never via a /blob/<sha> endpoint." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.base.http-server :as server]
            [vs.cljs.json :as json]))

;; ── In-language readers (native maps) ───────────────────────────────────

(defn- -absent?
  "falsy as a Worker reads it — nil / false / 0 / \"\""
  [v]
  (or (nil? v) (false? v) (= v 0) (= v "")))

(defn- -present
  "v, or nil when it is falsy (nil / false / 0 / \"\")"
  [v]
  (if (-absent? v) nil v))

(defn- -field
  "A native Ring-style map's field k: its keyword :k, else its bare \"k\" key; a falsy value reads as absent."
  [m k]
  (or (-present (get m (keyword k))) (-present (get m k))))

(defn- -bare
  "A key as a bare name: a keyword's (its ':' dropped), a string as it is."
  [k]
  (let [s (str k)] (if (str/starts-with? s ":") (subs s 1) s)))

(defn- -content-type-of
  "The content-type value of a native header map, the name in any case; nil when it names none."
  [hs]
  (when (map? hs)
    (some (fn [[k v]] (when (= "content-type" (str/lower-case (-bare k))) v)) hs)))

;; ── Request bodies ──────────────────────────────────────────────────────

(defn read-body
  "The request body: parsed JSON for application/json, else the text; nil without a body."
  [req]
  (let [b (:body req)]
    (cond (or (nil? b) (= b "")) nil
          (str/includes? (str/lower-case (or (-content-type-of (:headers req)) "")) "application/json") (json/read-str b)
          :else b)))

(defn json-body
  "The request's JSON body: :body-parsed when it is already parsed (vs.http.middleware/wrap-body-parser, an in-process
   caller), else the body text parsed (string-keyed maps); nil without a body. Invalid JSON throws."
  [req]
  (let [parsed (:body-parsed req)]
    (if (some? parsed)
      parsed
      (let [b (:body req)] (when (and (some? b) (not= b "")) (json/read-str b))))))

(defn json-field
  "Field k (a bare name, \"user_code\") of a parsed JSON body, json-body's answer: a map's (under :k, else \"k\"); nil
   when the body is nil."
  [body k]
  (cond (nil? body) nil
        (map? body) (let [v (get body (keyword k))] (if (some? v) v (get body k)))
        :else nil))

;; ── Response conversion ─────────────────────────────────────────────────

(defn ring->response-plan
  "The in-language half of ring-response->cf: the Worker Response a native
   Ring response map becomes, as data — {:status n :headers {name value}
   :body b :encode e}. No response at all → a 204 with no body. :status is
   the response's (200 when absent); header names are bare strings, a value
   a string or a vector of them (one header line each). e is how the body
   goes out: :none (no body), :text (a string, sent as it is), :json (a map /
   vector / seq / set, which the Worker stringifies with keyword-stripped
   keys) or :host (bytes, a stream, any other host value — the Worker
   decides). A content-type is added only when the response names none in
   any case: text/plain; charset=utf-8 for :text, application/json;
   charset=utf-8 for :json."
  [resp]
  (if (-absent? resp)
    {:status 204 :headers {} :body nil :encode :none}
    (let [status  (or (-field resp "status") 200)
          raw-hs  (-field resp "headers")
          headers (if (map? raw-hs) (reduce (fn [acc [k v]] (assoc acc (-bare k) v)) {} raw-hs) {})
          body    (let [b (get resp :body)] (if (nil? b) (get resp "body") b))
          [encode default-ct]
          (cond (nil? body)    [:none nil]
                (string? body) [:text "text/plain; charset=utf-8"]
                (or (map? body) (vector? body) (seq? body) (set? body)) [:json "application/json; charset=utf-8"]
                :else          [:host nil])]
      {:status  status
       :headers (if (and (some? default-ct) (nil? (-content-type-of headers)))
                  (assoc headers "content-type" default-ct)
                  headers)
       :body    body
       :encode  encode})))


(defn- -plan->ring
  "The Ring response vs.http-server/respond! takes for a ring->response-plan: a map or vector body is written as JSON,
   a string as it is, nothing as an empty body."
  [plan]
  {:status  (:status plan)
   :headers (:headers plan)
   :body    (case (:encode plan)
              :none ""
              :text (:body plan)
              :json (json/write-str (:body plan))
              (str (:body plan)))})

(defn ring-response
  "A handler's answer as the Ring response the host sends: a response map (any body) through ring->response-plan; nil
   is a 204; a :body-b64 (bytes as base64 text) goes out as it is."
  [resp]
  (let [b64 (when (map? resp) (:body-b64 resp))]
    (if (some? b64)
      (assoc (-plan->ring (ring->response-plan (dissoc resp :body-b64))) :body "" :body-b64 b64)
      (-plan->ring (ring->response-plan resp)))))

;; ── make-handler — the adapter ──────────────────────────────────────────

(defn- -error-response
  "A throw as a response: its data :status (an ex-info's), else 500, with its message as text"
  [err]
  (let [data (ex-data err)
        status (or (when (map? data) (-present (:status data))) 500)
        msg (or (-present (ex-message err)) "Internal Server Error")]
    {:status status :headers {"content-type" "text/plain"} :body msg}))

(defn make-handler
  "(make-handler ring-handler) — the Ring handler vs.http-server/serve takes: ring-handler's response through
   ring-response; a throw maps to its data :status / 500"
  [ring-handler]
  (fn [req]
    (try (ring-response (ring-handler req))
         (catch Exception e (-error-response e)))))

(defn serve
  "(serve ring-handler) — the Worker's `export default { fetch }`: answers requests through ring-handler until the host
   closes"
  [ring-handler]
  (server/serve (make-handler ring-handler)))

(defn websocket-request?
  "is `req` a WebSocket upgrade (header upgrade: websocket, in any case)?"
  [req]
  (= "websocket" (str/lower-case (str (get (:headers req) "upgrade")))))

(defn upgrade-websocket
  "(upgrade-websocket req opts) — accepts request `req`'s WebSocket upgrade through the host's `ws` family: opts {:tags
   [tag …] (strings: on a Durable Object the hibernation tags vs.host/ws-send-tag! fans out to) :on-event f (f the
   program's socket-event handler, vs.host/on-ws-event!: set when given)}. Returns {:status 101 :ws/socket sid}: the
   request is answered (vs.host/ws-accept!), so whatever the handler returns for it is not sent. Throws {:status 501}
   where no host serves `ws`, {:status 426} when req is not an upgrade."
  [req opts]
  (cond
    (not (host/serves? :ws))
    (throw (ex-info "upgradeWebSocket: no host serves a websocket op family" {:status 501}))
    (not (websocket-request? req))
    (throw (ex-info "upgradeWebSocket: the request is not a WebSocket upgrade" {:status 426}))
    :else
    (do (when (some? (:on-event opts)) (host/on-ws-event! (:on-event opts)))
        {:status 101 :headers {} :body nil
         :ws/socket (host/ws-accept! (:host/id req) (vec (or (:tags opts) [])))})))

(defn forward-do!
  "(forward-do! req do-binding name) — answers `req` with the Durable Object `name` of namespace `do-binding`'s answer to
   the request itself, unchanged both ways (vs.host/forward!): no body crosses the program, so a WebSocket upgrade's 101
   and socket reach the client. `url` (optional) is the URL the object sees, default the request's own; `headers` (a
   map, optional) are set over the request's own. Returns {:status 101} — the request is answered; what the handler
   returns for it is not sent"
  ([req do-binding name] (forward-do! req do-binding name nil nil))
  ([req do-binding name url] (forward-do! req do-binding name url nil))
  ([req do-binding name url headers]
   (host/forward! (:host/id req) do-binding name url headers)
   {:status 101 :headers {} :body nil}))

(defn forward-socket!
  "(forward-socket! req url headers) — answers `req`'s WebSocket upgrade with the socket `url` (http: or https:) answers an
   upgrade with, ONE WAY: what `url` sends reaches the client; nothing of the client's — a message, a header, its query,
   its close code — reaches `url`, and a message from the client closes the socket (1008). `headers` (a map) are the whole
   of what the upgrade sent to `url` carries, so a credential among them is `url`'s alone: no answer and no log names it.
   For a page that may watch what only its Worker may ask for. Returns {:status 101} — the request is answered: 101 and
   the socket, or 502 when `url` refused or did not answer. Throws {:status 426} when req is not an upgrade, {:status 501}
   where the host is not Cloudflare's (forward-do!'s family, :do)."
  [req url headers]
  (cond
    (not (host/serves? :do))
    (throw (ex-info "forward-socket!: no host serves it" {:status 501}))
    (not (websocket-request? req))
    (throw (ex-info "forward-socket!: the request is not a WebSocket upgrade" {:status 426}))
    :else
    (do (host/op! [:http :forward-socket (:host/id req) url headers])
        (swap! host/-taken conj (:host/id req))
        {:status 101 :headers {} :body nil})))

(defn forward-url!
  "(forward-url! req url opts) — answers `req` with what `url` answers a request of this method and body: the answer goes to
   the client as it comes, none of it crossing the program, and the program is free for the next request at once — where
   vs.host/fetch holds it until the whole answer is in, one request after another. opts:
     :headers  a map, the whole of what the request to `url` carries (the client's own headers are not passed on), so a
               credential among them is `url`'s alone; a redirect is not followed
     :method   a string; the request's own when absent
     :unset    names dropped from the answer's headers   :absent  a map set where the answer has none
     :set      a map set over the answer's headers
   Returns {:status 101} — the request is answered: `url`'s status and body, or 502 when it did not answer. Make it the
   handler's last act: a platform call after it belongs to a request whose turn is over. Throws {:status 501} where the host is
   not Cloudflare's (forward-do!'s family, :do)."
  [req url opts]
  (when-not (host/serves? :do)
    (throw (ex-info "forward-url!: no host serves it" {:status 501})))
  (host/op! [:http :forward-url (:host/id req) url (:method opts) (or (:headers opts) {})
             {:unset (vec (:unset opts)) :absent (or (:absent opts) {}) :set (or (:set opts) {})}])
  (swap! host/-taken conj (:host/id req))
  {:status 101 :headers {} :body nil})

;; ── wrap-env ────────────────────────────────────────────────────────────

(defn wrap-env
  "An identity wrapper kept for composition: a handler reads vars and secrets with System/getenv."
  [handler]
  (fn [req] (handler req)))

;; ── Durable Objects ─────────────────────────────────────────────────────

(def ^:private -hex-digits "0123456789ABCDEF")

(defn- -unreserved?
  "RFC 3986 unreserved, as a byte: A-Z a-z 0-9 - . _ ~"
  [b]
  (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122)) (and (>= b 48) (<= b 57))
      (= b 45) (= b 46) (= b 95) (= b 126)))

(defn url-encode
  "RFC 3986 percent-encoding of x (its string) for one URL component: an
   unreserved byte (A-Z a-z 0-9 - . _ ~) as it is, every other byte of its
   UTF-8 text as %XX in upper-case hex — encodeURIComponent's output, with
   ! ' ( ) * encoded too. In-language: a string here is its UTF-8 bytes."
  [x]
  (let [s (str x)
        n (count s)]
    (loop [i 0 out ""]
      (if (< i n)
        (let [b (.charCodeAt s i)]   ;; the BYTE at i (charCodeAt reads UTF-8 bytes on this leg); `(int (nth s i))` read a
                                     ;; byte only while nth re-encoded bytes >= 0x80 as Latin-1 characters (D2a fixed that)
          (recur (inc i)
                 (if (-unreserved? b)
                   (str out (subs s i (inc i)))
                   (str out "%" (subs -hex-digits (quot b 16) (inc (quot b 16)))
                        (subs -hex-digits (rem b 16) (inc (rem b 16)))))))
        out))))

(defn do-url
  "The Durable Object URL for path and query params (a map, names bare or
   keywords): https://do-internal<path>?name=value&…, every name and value
   percent-encoded (url-encode), in name order; no params, no query."
  [path params]
  (let [pairs (sort-by first (map (fn [[k v]] [(-bare k) (str v)]) params))]
    (if (empty? pairs)
      (str "https://do-internal" path)
      (str "https://do-internal" path "?"
           (str/join "&" (map (fn [[k v]] (str (url-encode k) "=" (url-encode v))) pairs))))))

(defn do-request
  "The request fetch-do / fetch-do-ring send a Durable Object, as data:
   {:method :path :params :body}. opts {:method :params :body}, a native map:
   :method as given, else POST with a body and GET without one; :params with
   bare string names (a keyword's ':' dropped) and string values; :body as
   given — the Worker sends it as JSON, an in-process DO receives it as it
   is; :headers — request headers for the object (bare lower-case names:
   x-domain-id, x-eve-domain-spec, the ones production's forward-to-do sets,
   b80bb555f:old/src/eve/worker.cljs:388-411). A falsy :method / :body reads
   as absent."
  [path opts]
  (let [body    (-field opts "body")
        params  (-field opts "params")
        headers (-field opts "headers")]
    (let [req {:method (or (-field opts "method") (if (some? body) "POST" "GET"))
               :path   path
               :params (if (map? params) (reduce (fn [acc [k v]] (assoc acc (-bare k) (str v))) {} params) {})
               :body   body}]
      ;; a request without headers carries no :headers key (the shape a relay test pins)
      (if (and (map? headers) (seq headers))
        (assoc req :headers (reduce (fn [acc [k v]] (assoc acc (str/lower-case (-bare k)) (str v))) {} headers))
        req))))

(defn do-reply->ring
  "A Durable Object's reply → the Ring response that relays it to the
   client: the DO's status — any status; a 4xx / 5xx is the client's answer
   too, never an exception —, its content type, and its body exactly as the
   DO sent it (nil when empty: a 204 / 304 carries none). The DO's other
   headers are its own and are not relayed. reply {:status :headers :body}:
   as the Worker reads it off the DO's Response, or as an in-process DO
   answers (a status-less reply is Ring's 200)."
  [reply]
  (let [ct   (-content-type-of (-field reply "headers"))
        body (let [b (get reply :body)] (if (nil? b) (get reply "body") b))]
    {:status  (or (-field reply "status") 200)
     :headers (if (some? ct) {"content-type" ct} {})
     :body    (if (= "" body) nil body)}))


(defn fetch-do
  "(fetch-do env do-binding domain-id path opts) — fetch a Durable Object by a stable id from the domain; opts {:method
   :params :body} (do-request); the parsed JSON or text; a non-2xx throws with data {:status :body}. An RPC: a handler
   whose answer IS the DO's answer relays it with fetch-do-ring instead. (env is unused: the binding is the host's.)"
  ([env do-binding domain-id path] (fetch-do env do-binding domain-id path nil))
  ([_env do-binding domain-id path opts]
   (let [req  (do-request path opts)
         body (:body req)
         resp (host/do-fetch do-binding domain-id (do-url (:path req) (:params req))
                             {:method (:method req)
                              :headers (merge (:headers req) (if (some? body) {"content-type" "application/json"} {}))
                              :body (when (some? body) (if (string? body) body (json/write-str body)))})
         status (:status resp)]
     (if (or (< status 200) (>= status 300))
       (throw (ex-info (str "DO " do-binding "/" domain-id path ": " status " " (:body resp))
                       {:status status :body (:body resp)}))
       (let [ct (or (get (:headers resp) "content-type") "")]
         (if (str/includes? ct "json") (json/read-str (:body resp)) (:body resp)))))))

(defn fetch-do-ring
  "(fetch-do-ring env do-binding domain-id path opts) — forward a request to the Durable Object for domain-id and answer
   with its reply AS the Ring response, whatever its status: do-reply->ring. fetch-do is an RPC (the parsed JSON; a
   throw on non-2xx); this is a relay. opts as do-request. An in-process DO — env's do-binding a function (domain-id
   request) -> reply, request as do-request builds it — is relayed as it comes (a test's stub, a local simulation)."
  ([env do-binding domain-id path] (fetch-do-ring env do-binding domain-id path nil))
  ([env do-binding domain-id path opts]
   (let [request (do-request path opts)
         target  (when (map? env) (get env do-binding))]
     (if (fn? target)
       (do-reply->ring (target domain-id request))
       (let [body (:body request)
             resp (host/do-fetch do-binding domain-id (do-url (:path request) (:params request))
                                 {:method (:method request)
                                  :headers (merge (:headers request) (if (some? body) {"content-type" "application/json"} {}))
                                  :body (when (some? body) (if (string? body) body (json/write-str body)))})]
         (do-reply->ring resp))))))

;; ── The object's own alarm ──────────────────────────────────────────────

(def ALARM-PATH
  "the path of the request a Durable Object wrapper delivers when the object's own alarm (set-alarm!) is due: POST
   /__vs/alarm, answered like any other request (vs/hosts/cloudflare/do.mjs alarm()); what it means is the program's"
  "/__vs/alarm")

(defn set-alarm!
  "(set-alarm! ms) — in a Durable Object: the object's own alarm, due `ms` milliseconds from now. The wrapper keeps the
   due time in the object's storage, so it outlives the program and the instance, and delivers POST ALARM-PATH to the
   program when it is due. One alarm per object: a later call moves it. nil"
  [ms]
  (host/value! [:timer :alarm ms])
  nil)

(defn get-alarm
  "(get-alarm) — in a Durable Object: when the object's own alarm (set-alarm!) is due, in milliseconds since 1970; nil
   when none is set"
  []
  (host/value! [:timer :alarm-get]))

(defn delete-alarm!
  "(delete-alarm!) — in a Durable Object: the object's own alarm (set-alarm!) removed; it is not delivered. nil"
  []
  (host/value! [:timer :alarm-delete])
  nil)
