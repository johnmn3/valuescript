(ns vs.host.dispatch
  "Wave 6 PREP — dispatch from the vs.host carriers (frame and WASI)
   to the host implementations (vs.host family functions / VS_HOST_OPS).

   Plan of record: IMPL-PLAN.md §5 Wave 6 (host dispatch) and
   wasi-capability-mapping-IMPL-PLAN.md §8.1 (families → protocols →
   carrier family). The Phase 1 in-memory carriers in vs.host.frame and
   vs.host.wasi stay unchanged; this namespace is the host-dispatch
   route. A protocol method on a host-backed carrier calls dispatch!,
   which requires the family and invokes the backend. live-backend
   calls the vs.host/* implementations. An unknown op, or a family the
   host does not serve, fails loudly — the same shape as
   vs.host/require-family! (`no host serves op family :x`)."
  {:vs/lang true}
  (:require [vs.cap :as cap]
            [vs.host :as host]))

;; ── known host ops (VS_HOST_OPS families × verbs) ───────────────────

(def ops
  "Known host operations: family keyword → set of verbs. A pair not
   in this table is an unknown host op and fails loudly."
  {:timer #{:wait :waits :now :resolution :mono-now :mono-resolution}
   :random #{:bytes :hex :u64}
   :kv #{:get :put :delete :list :exists}
   :fetch #{:send :fetch}
   :http #{:next-request :respond :handle}
   :net #{:listen :connect :accept :read :write :close
          :resolve :tcp-create :udp-create}
   :opfs #{:read :write :delete :list}
   :idb #{:get :put :delete :keys}
   :sql #{:exec}
   :worker #{:spawn :send :recv :close :next :post-parent}
   :prove #{:compile-noir :execute :prove :verify :vk :chonk}
   :proc #{:run :spawn :wait :open :kill}})

(def family-carriers
  "IMPL-PLAN §8.1: vs.host family → {:protocols … :carriers …}.
   :frame and :wasi name the host-backed carrier constructors below."
  {:net    {:protocols '[INetwork ITcpSocket IUdpSocket]
            :carriers {:frame 'frame-net :wasi 'wasi-network}}
   :http   {:protocols '[IHttpHandler]
            :carriers {:frame 'frame-http-handler}}
   :fetch  {:protocols '[IHttpClient]
            :carriers {:frame 'frame-http-client :wasi 'wasi-http-client}}
   :kv     {:protocols '[IKvStore]
            :carriers {:frame 'frame-kv}}
   :timer  {:protocols '[IWallClock IMonotonicClock]
            :carriers {:frame 'frame-timer
                       :wasi 'wasi-wall-clock}}
   :opfs   {:protocols '[IDescriptor]
            :carriers {:frame 'frame-fs :wasi 'wasi-dir}}
   :idb    {:protocols '[IDescriptor]
            :carriers {:frame 'frame-idb}}
   :random {:protocols '[ISecureRandom]
            :carriers {:frame 'frame-random :wasi 'wasi-random}}})

(defn known-op?
  "is [family verb] in the known host-op table?"
  [family verb]
  (contains? (get ops family) verb))

(defn- unknown-op!
  [family verb]
  (throw (ex-info (str "unknown host op " (pr-str family) "/" (pr-str verb))
                  {:family family
                   :verb verb
                   :code "unknown-op"})))

(defn- unserved!
  [backend family]
  (let [nm (or (:name backend) "test")]
    (throw (ex-info (str "no host serves op family " (pr-str family))
                    {:family family
                     :host nm
                     :code "unserved-family"
                     :served (or (:served backend) #{})}))))

(defn serves?
  "does this backend announce family?"
  [backend family]
  (contains? (or (:served backend) #{}) family))

(defn dispatch!
  "Require the family, then invoke (family, verb, args) on backend.
   Unknown ops and unserved families fail loudly. args is a vector."
  ([backend family verb] (dispatch! backend family verb []))
  ([backend family verb args]
   (when (not (known-op? family verb))
     (unknown-op! family verb))
   (when (not (serves? backend family))
     (unserved! backend family))
   (when-let [log (:log backend)]
     (swap! log conj [family verb args]))
   (let [inv (:invoke backend)]
     (if inv
       (inv family verb args)
       (let [impl (get (:impl backend) [family verb])]
         (if impl
           (impl args)
           nil))))))

(defn test-backend
  "A host backend for tests. :served is the announced family set (a set
   of keywords). :impl is a map of [family verb] → (fn [args] …).
   Each invocation is appended to the :log atom as [family verb args]."
  ([] (test-backend {}))
  ([opts]
   (let [log (or (:log opts) (atom []))
         served (or (:served opts) #{})
         impl (or (:impl opts) {})]
     {:name (or (:name opts) "test")
      :served served
      :impl impl
      :log log
      :invoke (fn [family verb args]
                (let [f (get impl [family verb])]
                  (if f (f args) nil)))})))

(defn- live-invoke
  "Route a known op to the vs.host implementation of the same name."
  [family verb args]
  (cond
    (and (= family :timer) (= verb :wait)) (apply host/timer-wait args)
    (and (= family :timer) (= verb :waits)) (host/timer-waits)
    (and (= family :random) (= verb :hex)) (apply host/random-hex args)
    (and (= family :random) (= verb :bytes)) (host/random-hex (or (first args) 0))
    (and (= family :kv) (= verb :get)) (apply host/kv-get args)
    (and (= family :kv) (= verb :put)) (apply host/kv-put args)
    (and (= family :kv) (= verb :delete)) (apply host/kv-delete args)
    (and (= family :kv) (= verb :list)) (apply host/kv-list args)
    (and (= family :fetch) (= verb :send)) (apply host/fetch args)
    (and (= family :fetch) (= verb :fetch)) (apply host/fetch args)
    (and (= family :http) (= verb :next-request)) (host/next-request)
    (and (= family :http) (= verb :respond)) (apply host/respond! args)
    (and (= family :net) (= verb :listen)) (apply host/net-listen args)
    (and (= family :net) (= verb :connect)) (apply host/net-connect args)
    (and (= family :net) (= verb :accept)) (apply host/net-accept args)
    (and (= family :net) (= verb :read)) (apply host/net-read args)
    (and (= family :net) (= verb :write)) (apply host/net-write args)
    (and (= family :net) (= verb :close)) (apply host/net-close args)
    (and (= family :opfs) (= verb :read)) (apply host/opfs-read args)
    (and (= family :opfs) (= verb :write)) (apply host/opfs-write args)
    (and (= family :opfs) (= verb :delete)) (apply host/opfs-delete args)
    (and (= family :opfs) (= verb :list)) (host/opfs-list)
    (and (= family :idb) (= verb :get)) (apply host/idb-get args)
    (and (= family :idb) (= verb :put)) (apply host/idb-put args)
    (and (= family :idb) (= verb :delete)) (apply host/idb-delete args)
    (and (= family :idb) (= verb :keys)) (apply host/idb-keys args)
    (and (= family :sql) (= verb :exec)) (apply host/sql-exec args)
    :else (unknown-op! family verb)))

(defn live-backend
  "A backend that dispatches to the vs.host implementations and
   announces (vs.host/served). Under `vs test` with no VS_HOST_OPS,
   every family is unserved and dispatch! fails loudly."
  []
  {:name (host/host-name)
   :served (host/served)
   :invoke (fn [family verb args] (live-invoke family verb args))})

(defn- call
  [handle family verb args]
  (dispatch! (:backend handle) family verb args))

;; ── request / response values ───────────────────────────────────────

(deftype HostHttpReq [handle]
  cap/IHttpRequest
  (request-method [r] (or (:method handle) "GET"))
  (request-path [r] (or (:path handle) "/"))
  (request-headers [r] (or (:headers handle) {}))
  (request-body [r] (or (:body handle) "")))

(deftype HostHttpResp [handle]
  cap/IHttpResponse
  (response-status [r] (or (:status handle) 200))
  (response-headers [r] (or (:headers handle) {}))
  (response-body [r] (or (:body handle) "")))

(defn http-request
  "an IHttpRequest value for send-request / handle tests"
  [handle]
  (HostHttpReq. (or handle {})))

(defn http-response
  "an IHttpResponse value"
  [handle]
  (HostHttpResp. (or handle {})))

(defn- wrap-resp [v]
  (if (instance? HostHttpResp v)
    v
    (HostHttpResp. (if (map? v) v {:body (str v) :status 200}))))

;; ── frame carriers (IMPL-PLAN §8.1, Family B) ───────────────────────

(deftype HostTimerClock [handle]
  cap/IWallClock
  (now [c] (call handle :timer :now []))
  (resolution [c] (call handle :timer :resolution []))
  cap/IMonotonicClock
  (monotonic-now [c] (call handle :timer :mono-now []))
  (monotonic-resolution [c] (call handle :timer :mono-resolution [])))

(deftype HostFrameRandom [handle]
  cap/ISecureRandom
  (get-random-bytes [r len] (call handle :random :bytes [len]))
  (get-random-u64 [r] (call handle :random :u64 [])))

(deftype HostKvStore [handle]
  cap/IKvStore
  (kv-get [s key] (call handle :kv :get [key]))
  (kv-set [s key value]
    (call handle :kv :put [key value])
    s)
  (kv-delete [s key]
    (call handle :kv :delete [key])
    s)
  (kv-exists [s key]
    (let [v (call handle :kv :exists [key])]
      (if (nil? v) (not (nil? (call handle :kv :get [key]))) v))))

(deftype HostHttpClient [handle]
  cap/IHttpClient
  (send-request [c request]
    (wrap-resp (call handle :fetch :send [(cap/request-path request)]))))

(deftype HostNet [handle]
  cap/INetwork
  (tcp-create [n family] (call handle :net :tcp-create [family]))
  (udp-create [n family] (call handle :net :udp-create [family]))
  (resolve [n name] (call handle :net :resolve [name]))
  cap/IInstanceNetwork
  (instance-network [n] n)
  cap/INameLookup
  (name-lookup [n] n))

(deftype HostFsDir [handle]
  cap/IDescriptor
  (open-at [d path opts] (call handle :opfs :read [path]) d)
  (stat-at [d path] {:name path})
  (read-dir [d] (or (call handle :opfs :list []) []))
  (create-dir-at [d path] d)
  (unlink-at [d path] (call handle :opfs :delete [path]) d)
  (rename-at [d path to-d to] d)
  (sync [d] :ok)
  (readlink-at [d path] path)
  (set-size-at [d path size] d)
  (set-times-at [d path times] d)
  (read-via-stream [d path] (call handle :opfs :read [path]))
  (write-via-stream [d path]
    (fn [bytes] (call handle :opfs :write [path bytes])))
  cap/IReadableDescriptor
  (readable-descriptor [d] d)
  cap/IWritableDescriptor
  (writable-descriptor [d] d)
  cap/IDescriptorStreams
  (descriptor-streams [d] d))

(deftype HostIdb [handle]
  cap/IDescriptor
  (open-at [d path opts] (call handle :idb :get [(:store handle) path]) d)
  (stat-at [d path] {:name path})
  (read-dir [d] (or (call handle :idb :keys [(:store handle)]) []))
  (create-dir-at [d path] d)
  (unlink-at [d path] (call handle :idb :delete [(:store handle) path]) d)
  (rename-at [d path to-d to] d)
  (sync [d] :ok)
  (readlink-at [d path] path)
  (set-size-at [d path size] d)
  (set-times-at [d path times] d)
  (read-via-stream [d path] (call handle :idb :get [(:store handle) path]))
  (write-via-stream [d path]
    (fn [bytes] (call handle :idb :put [(:store handle) path bytes])))
  cap/IReadableDescriptor
  (readable-descriptor [d] d)
  cap/IWritableDescriptor
  (writable-descriptor [d] d)
  cap/IDescriptorStreams
  (descriptor-streams [d] d))

(deftype HostHttpHandler [handle]
  cap/IHttpHandler
  (handle [h request]
    (wrap-resp (call handle :http :handle [(cap/request-path request)]))))

(defn frame-timer [backend] (HostTimerClock. {:backend backend}))
(defn frame-random [backend] (HostFrameRandom. {:backend backend}))
(defn frame-kv [backend] (HostKvStore. {:backend backend}))
(defn frame-http-client [backend] (HostHttpClient. {:backend backend}))
(defn frame-net [backend] (HostNet. {:backend backend}))
(defn frame-fs [backend] (HostFsDir. {:backend backend}))
(defn frame-idb
  ([backend] (frame-idb backend "default"))
  ([backend store] (HostIdb. {:backend backend :store store})))
(defn frame-http-handler [backend] (HostHttpHandler. {:backend backend}))

;; ── WASI carriers (IMPL-PLAN §2 Family A / §8.1) ────────────────────

(deftype HostWallClock [handle]
  cap/IWallClock
  (now [c] (call handle :timer :now []))
  (resolution [c] (call handle :timer :resolution [])))

(deftype HostMonoClock [handle]
  cap/IMonotonicClock
  (monotonic-now [c] (call handle :timer :mono-now []))
  (monotonic-resolution [c] (call handle :timer :mono-resolution [])))

(deftype HostWasiRandom [handle]
  cap/ISecureRandom
  (get-random-bytes [r len] (call handle :random :bytes [len]))
  (get-random-u64 [r] (call handle :random :u64 [])))

(deftype HostWasiNetwork [handle]
  cap/INetwork
  (tcp-create [n family] (call handle :net :tcp-create [family]))
  (udp-create [n family] (call handle :net :udp-create [family]))
  (resolve [n name] (call handle :net :resolve [name]))
  cap/IInstanceNetwork
  (instance-network [n] n)
  cap/INameLookup
  (name-lookup [n] n))

(deftype HostWasiHttpClient [handle]
  cap/IHttpClient
  (send-request [c request]
    (wrap-resp (call handle :fetch :send [(cap/request-path request)]))))

(deftype HostWasiDir [handle]
  cap/IDescriptor
  (open-at [d path opts] (call handle :opfs :read [path]) d)
  (stat-at [d path] {:name path})
  (read-dir [d] (or (call handle :opfs :list []) []))
  (create-dir-at [d path] d)
  (unlink-at [d path] (call handle :opfs :delete [path]) d)
  (rename-at [d path to-d to] d)
  (sync [d] :ok)
  (readlink-at [d path] path)
  (set-size-at [d path size] d)
  (set-times-at [d path times] d)
  (read-via-stream [d path] (call handle :opfs :read [path]))
  (write-via-stream [d path]
    (fn [bytes] (call handle :opfs :write [path bytes])))
  cap/IReadableDescriptor
  (readable-descriptor [d] d)
  cap/IWritableDescriptor
  (writable-descriptor [d] d)
  cap/IDescriptorStreams
  (descriptor-streams [d] d))

(defn wasi-wall-clock [backend] (HostWallClock. {:backend backend}))
(defn wasi-mono-clock [backend] (HostMonoClock. {:backend backend}))
(defn wasi-random [backend] (HostWasiRandom. {:backend backend}))
(defn wasi-network [backend] (HostWasiNetwork. {:backend backend}))
(defn wasi-http-client [backend] (HostWasiHttpClient. {:backend backend}))
(defn wasi-dir [backend] (HostWasiDir. {:backend backend}))
