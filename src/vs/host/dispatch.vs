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
   in this table is an unknown host op and fails loudly. Every pair has
   its arm in live-invoke: a vs.host op, or (the clocks) the WASI clock
   the program reads itself. A carrier method no host op serves is not
   here: it refuses (not-served!) without dispatching (W4, W6)."
  {:timer #{:wait :waits :now :resolution :mono-now :mono-resolution}
   :random #{:bytes :hex :u64}
   :kv #{:get :put :delete :list :exists}
   :fetch #{:send :fetch}
   :http #{:next-request :respond}
   :net #{:listen :connect :accept :read :write :close}
   :opfs #{:read :write :delete :list}
   :idb #{:get :put :delete :keys}
   :sql #{:exec}
   :worker #{:spawn :send :recv :close :next :post-parent}
   :prove #{:compile-noir :execute :prove :verify :vk :chonk}
   :proc #{:run :spawn :wait :open :kill}
   :ws #{:accept :send :send-tag :close}})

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

(defn- hex-u64
  "the 16 hex digits `h` as the 64 bits of a long (two's complement past 2^63)"
  [h]
  (reduce (fn [acc i]
            (let [c (.charCodeAt h i)
                  d (if (<= 48 c 57) (- c 48) (+ 10 (- c 97)))]
              (bit-or (bit-shift-left acc 4) d)))
          0 (range 16)))

(defn- live-invoke
  "Route a known op to the vs.host implementation of the same name."
  [family verb args]
  (cond
    (and (= family :timer) (= verb :wait)) (apply host/timer-wait args)
    (and (= family :timer) (= verb :waits)) (host/timer-waits)
    ;; the clocks are the program's own WASI clocks (clock_time_get: realtime in ms, monotonic in ns), each read in the
    ;; unit its resolution names
    (and (= family :timer) (= verb :now)) (System/currentTimeMillis)
    (and (= family :timer) (= verb :resolution)) 1
    (and (= family :timer) (= verb :mono-now)) (System/nanoTime)
    (and (= family :timer) (= verb :mono-resolution)) 1
    (and (= family :random) (= verb :hex)) (apply host/random-hex args)
    (and (= family :random) (= verb :bytes)) (host/random-hex (or (first args) 0))
    (and (= family :random) (= verb :u64)) (hex-u64 (host/random-hex 8))
    (and (= family :kv) (= verb :exists)) (some? (apply host/kv-get args))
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
    (and (= family :worker) (= verb :spawn)) (apply host/worker-spawn! args)
    (and (= family :worker) (= verb :send)) (apply host/worker-send! args)
    (and (= family :worker) (= verb :recv)) (apply host/worker-recv! args)
    (and (= family :worker) (= verb :close)) (apply host/worker-close! args)
    (and (= family :worker) (= verb :next)) (apply host/worker-next! args)
    (and (= family :worker) (= verb :post-parent)) (apply host/worker-post-parent! args)
    (and (= family :prove) (= verb :compile-noir)) (apply host/prove-compile-noir args)
    (and (= family :prove) (= verb :execute)) (apply host/prove-execute args)
    (and (= family :prove) (= verb :prove)) (apply host/prove-prove args)
    (and (= family :prove) (= verb :verify)) (apply host/prove-verify args)
    (and (= family :prove) (= verb :vk)) (apply host/prove-vk args)
    (and (= family :prove) (= verb :chonk)) (apply host/prove-chonk args)
    (and (= family :proc) (= verb :run)) (apply host/proc-run args)
    (and (= family :proc) (= verb :spawn)) (apply host/proc-spawn args)
    (and (= family :proc) (= verb :wait)) (apply host/proc-wait args)
    (and (= family :proc) (= verb :open)) (apply host/proc-open args)
    (and (= family :proc) (= verb :kill)) (apply host/proc-kill args)
    (and (= family :ws) (= verb :accept)) (apply host/ws-accept! args)
    (and (= family :ws) (= verb :send)) (apply host/ws-send! args)
    (and (= family :ws) (= verb :send-tag)) (apply host/ws-send-tag! args)
    (and (= family :ws) (= verb :close)) (apply host/ws-close! args)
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

(defn- not-served!
  "a carrier method no host op serves: refused, loudly (W6) — never an answer of success that did nothing"
  [family what]
  (host/raise (str "no host serves " what " (no " (name family) " op does it)")
              "vs.host.dispatch" (name family) "not-served" {:family family :op what}))

(defn- request-init
  "the IHttpRequest `request` as vs.host/fetch's init: its method, headers and body (an empty body is none)"
  [request]
  (let [b (cap/request-body request)]
    {:method (cap/request-method request)
     :headers (cap/request-headers request)
     :body (if (or (nil? b) (= "" b)) nil b)}))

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
    (wrap-resp (call handle :fetch :send [(cap/request-path request) (request-init request)]))))

(deftype HostNet [handle]
  cap/INetwork
  (tcp-create [n family] (not-served! :net "tcp-create"))
  (udp-create [n family] (not-served! :net "udp-create"))
  (resolve [n name] (not-served! :net "resolve"))
  cap/IInstanceNetwork
  (instance-network [n] n)
  cap/INameLookup
  (name-lookup [n] n))

(deftype HostFsDir [handle]
  cap/IDescriptor
  (open-at [d path opts] (call handle :opfs :read [path]) d)
  (stat-at [d path] (not-served! :opfs "stat-at"))
  (read-dir [d] (or (call handle :opfs :list []) []))
  (create-dir-at [d path] (not-served! :opfs "create-dir-at"))
  (unlink-at [d path] (call handle :opfs :delete [path]) d)
  (rename-at [d path to-d to] (not-served! :opfs "rename-at"))
  (sync [d] (not-served! :opfs "sync"))
  (readlink-at [d path] (not-served! :opfs "readlink-at"))
  (set-size-at [d path size] (not-served! :opfs "set-size-at"))
  (set-times-at [d path times] (not-served! :opfs "set-times-at"))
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
  (stat-at [d path] (not-served! :idb "stat-at"))
  (read-dir [d] (or (call handle :idb :keys [(:store handle)]) []))
  (create-dir-at [d path] (not-served! :idb "create-dir-at"))
  (unlink-at [d path] (call handle :idb :delete [(:store handle) path]) d)
  (rename-at [d path to-d to] (not-served! :idb "rename-at"))
  (sync [d] (not-served! :idb "sync"))
  (readlink-at [d path] (not-served! :idb "readlink-at"))
  (set-size-at [d path size] (not-served! :idb "set-size-at"))
  (set-times-at [d path times] (not-served! :idb "set-times-at"))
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
    (not-served! :http "handle: a host hands the program its requests (vs.http-server/serve); no op handles one for it")))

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
  (tcp-create [n family] (not-served! :net "tcp-create"))
  (udp-create [n family] (not-served! :net "udp-create"))
  (resolve [n name] (not-served! :net "resolve"))
  cap/IInstanceNetwork
  (instance-network [n] n)
  cap/INameLookup
  (name-lookup [n] n))

(deftype HostWasiHttpClient [handle]
  cap/IHttpClient
  (send-request [c request]
    (wrap-resp (call handle :fetch :send [(cap/request-path request) (request-init request)]))))

(deftype HostWasiDir [handle]
  cap/IDescriptor
  (open-at [d path opts] (call handle :opfs :read [path]) d)
  (stat-at [d path] (not-served! :opfs "stat-at"))
  (read-dir [d] (or (call handle :opfs :list []) []))
  (create-dir-at [d path] (not-served! :opfs "create-dir-at"))
  (unlink-at [d path] (call handle :opfs :delete [path]) d)
  (rename-at [d path to-d to] (not-served! :opfs "rename-at"))
  (sync [d] (not-served! :opfs "sync"))
  (readlink-at [d path] (not-served! :opfs "readlink-at"))
  (set-size-at [d path size] (not-served! :opfs "set-size-at"))
  (set-times-at [d path times] (not-served! :opfs "set-times-at"))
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
