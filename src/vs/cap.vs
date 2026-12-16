(ns vs.cap
  "vs.cap — the capability registry (wasi-capability-mapping IMPL-PLAN §1.1,
   frozen at W0-B of the Bazel build-out) and the Phase 1 defprotocols
   (§1.2–§1.3). One registry: every capability protocol registers here, and
   the tools (census, world synthesis, lockfile) read this namespace, never
   source text. vs.cap holds protocols and registry data only — no fns that
   touch a host (IMPL-PLAN §3). Since type-system unit 4 it also holds the
   ceiling algebra (after *roots*): pure functions over ceiling data.")

(def wasi-version
  "The 0.2.x pin the toolchain emits (IMPL-PLAN §5.2). Lives in exactly one
   place: this var."
  "0.2.6")

(def capabilities
  "name (string, WASI interface) -> descriptor. The single source of truth;
   every protocol below registers here. Tools (census, world synthesis,
   lockfile) read this, never source text."
  {"wasi:io/error"        {:package "wasi:io"        :status :standard :since "0.2.0"}
   "wasi:io/streams"      {:package "wasi:io"        :status :standard :since "0.2.0" :p3 :absorbed}
   "wasi:io/poll"         {:package "wasi:io"        :status :standard :since "0.2.0" :p3 :absorbed}
   "wasi:clocks/wall-clock"      {:package "wasi:clocks" :status :standard :since "0.2.0"}
   "wasi:clocks/monotonic-clock" {:package "wasi:clocks" :status :standard :since "0.2.0"}
   "wasi:random/random"          {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:random/insecure"        {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:random/insecure-seed"   {:package "wasi:random" :status :standard :since "0.2.0"}
   "wasi:filesystem/types"       {:package "wasi:filesystem" :status :standard :since "0.2.0"}
   "wasi:filesystem/preopens"    {:package "wasi:filesystem" :status :standard :since "0.2.0"}
   "wasi:sockets/network"            {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/instance-network"   {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/tcp"                {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/tcp-create-socket"  {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/udp"                {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/udp-create-socket"  {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:sockets/ip-name-lookup"     {:package "wasi:sockets" :status :standard :since "0.2.0"}
   "wasi:cli/environment"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/exit"         {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stdin"        {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stdout"       {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/stderr"       {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-input"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-output" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stdin"  {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stdout" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:cli/terminal-stderr" {:package "wasi:cli" :status :standard :since "0.2.0"}
   "wasi:http/types"           {:package "wasi:http" :status :standard :since "0.2.0"}
   "wasi:http/outgoing-handler" {:package "wasi:http" :status :standard :since "0.2.0"}
   "wasi:http/incoming-handler" {:package "wasi:http" :status :standard :since "0.2.0" :direction :export}
   ;; provisional (Phase 1–2 proposals; protocol shapes may move with the WIT)
   "wasi:keyvalue/store"  {:status :provisional}
   "wasi:messaging/messaging" {:status :provisional}
   "wasi:runtime-config/store" {:status :provisional}
   ;; extensions (MAPPING.md §6)
   "vsx:eval"    {:status :extension}
   "vsx:threads" {:status :extension}
   "vsx:host"    {:status :extension}})

;; ---------------------------------------------------------------------------
;; Protocol method uniqueness (reading recorded for the mailbox):
;; VS defprotocol emits a defn per method in this namespace, so two protocols
;; here cannot share a method name (the later defn would steal dispatch).
;; Union methods therefore live on the union protocol; language-level facets
;; (IReadableDescriptor, IWritableDescriptor, IDescriptorStreams, INameLookup,
;; ITcpListener) are real defprotocols with a single uniquely named witness
;; method so satisfies?/extend-type work, and their WASI method membership is
;; recorded in `protocols`. Where two primary interfaces share a WIT name
;; (clocks now/resolution, tcp/udp bind, outgoing/incoming handle), the
;; Clojure method is prefixed and `:wit` holds the WIT function name.
;; IIoError and IHttpTypes are data conventions, not dispatch protocols
;; (IMPL-PLAN §1.4 and §1.3). ISql is not defined: wasi-sql is not in the
;; frozen registry. IByteSource is the §9 public byte-source surface over
;; wasi:io/streams. IPollable is defined here and marked :internal-to "vs.io".
;; ---------------------------------------------------------------------------

;; io
(defprotocol IInputStream
  "wasi:io/streams — an input stream. Public reads go through IByteSource
   where a 0.3-shaped source is wanted (IMPL-PLAN §9); IPollable is not
   exposed on this protocol."
  {:capability "wasi:io/streams"}
  (read [s len] {:wit "read"})
  (blocking-read [s len] {:wit "blocking-read"})
  (skip [s len] {:wit "skip"})
  (blocking-skip [s len] {:wit "blocking-skip"}))

(defprotocol IOutputStream
  "wasi:io/streams — an output stream."
  {:capability "wasi:io/streams"}
  (check-write [s] {:wit "check-write"})
  (write [s bytes] {:wit "write"})
  (blocking-write-and-flush [s bytes] {:wit "blocking-write-and-flush"})
  (flush [s] {:wit "flush"})
  (blocking-flush [s] {:wit "blocking-flush"})
  (write-zeroes [s len] {:wit "write-zeroes"})
  (blocking-write-zeroes-and-flush [s len] {:wit "blocking-write-zeroes-and-flush"})
  (splice [s src len] {:wit "splice"})
  (blocking-splice [s src len] {:wit "blocking-splice"}))

(defprotocol IPollable
  "wasi:io/poll — a pollable. Marked internal to vs.io (IMPL-PLAN §9); public
   code composes IByteSource / sinks, not pollables."
  {:capability "wasi:io/poll" :internal-to "vs.io"}
  (ready [p] {:wit "ready"})
  (block-pollable [p] {:wit "block"}))

(defprotocol IByteSource
  "wasi:io/streams — obtain a byte-source value (IMPL-PLAN §9). In 0.3 this
   lowers to stream<u8> + future; public code does not change."
  {:capability "wasi:io/streams"}
  (read-bytes [src len]))

;; clocks
(defprotocol IWallClock
  "wasi:clocks/wall-clock"
  {:capability "wasi:clocks/wall-clock"}
  (now [c] {:wit "now"})
  (resolution [c] {:wit "resolution"}))

(defprotocol IMonotonicClock
  "wasi:clocks/monotonic-clock — method names are prefixed because `now`
   and `resolution` are already IWallClock methods in this namespace."
  {:capability "wasi:clocks/monotonic-clock"}
  (monotonic-now [c] {:wit "now"})
  (monotonic-resolution [c] {:wit "resolution"}))

;; random
(defprotocol ISecureRandom
  "wasi:random/random"
  {:capability "wasi:random/random"}
  (get-random-bytes [r len] {:wit "get-random-bytes"})
  (get-random-u64 [r] {:wit "get-random-u64"}))

(defprotocol IInsecureRandom
  "wasi:random/insecure"
  {:capability "wasi:random/insecure"}
  (get-insecure-random-bytes [r len] {:wit "get-insecure-random-bytes"})
  (get-insecure-random-u64 [r] {:wit "get-insecure-random-u64"}))

(defprotocol IInsecureSeed
  "wasi:random/insecure-seed"
  {:capability "wasi:random/insecure-seed"}
  (insecure-seed [r] {:wit "insecure-seed"}))

;; filesystem
(defprotocol IDescriptor
  "wasi:filesystem/types — a directory or file descriptor. All paths are
   relative to the descriptor; there is no absolute-path operation. This
   is the union protocol (IMPL-PLAN §1.2). Facets below share this
   capability and record their method membership in `protocols`."
  {:capability "wasi:filesystem/types"}
  (open-at [d path opts] {:wit "open-at"})
  (stat-at [d path] {:wit "stat-at"})
  (read-dir [d] {:wit "read-directory"})
  (create-dir-at [d path] {:wit "create-directory-at"})
  (unlink-at [d path] {:wit "unlink-file-at"})
  (rename-at [d path to-d to] {:wit "rename-at"})
  (sync [d] {:wit "sync-data"})
  (readlink-at [d path] {:wit "readlink-at"})
  (set-size-at [d path size] {:wit "set-size-at"})
  (set-times-at [d path times] {:wit "set-times-at"})
  (read-via-stream [d path] {:wit "read-via-stream"})
  (write-via-stream [d path] {:wit "write-via-stream"}))

(defprotocol IReadableDescriptor
  "Language-level read facet of wasi:filesystem/types (IMPL-PLAN §1.2).
   Callable methods live on IDescriptor; this witness makes the facet a
   real protocol a carrier may implement independently."
  {:capability "wasi:filesystem/types" :facet :read :facet-of IDescriptor}
  (readable-descriptor [d]))

(defprotocol IWritableDescriptor
  "Language-level write facet of wasi:filesystem/types (IMPL-PLAN §1.2)."
  {:capability "wasi:filesystem/types" :facet :write :facet-of IDescriptor}
  (writable-descriptor [d]))

(defprotocol IDescriptorStreams
  "Language-level streams facet of wasi:filesystem/types (IMPL-PLAN §1.2).
   In 0.3 read-via-stream / write-via-stream return tuple<stream, future>."
  {:capability "wasi:filesystem/types" :facet :streams :facet-of IDescriptor}
  (descriptor-streams [d]))

(defprotocol IPreopens
  "wasi:filesystem/preopens"
  {:capability "wasi:filesystem/preopens"}
  (get-directories [p] {:wit "get-directories"}))

;; sockets
(defprotocol INetwork
  "wasi:sockets/network — tcp-create / udp-create / resolve are separately
   tagged methods (IMPL-PLAN §1.3)."
  {:capability "wasi:sockets/network"}
  (tcp-create [n family] {:wit "tcp-create"})
  (udp-create [n family] {:wit "udp-create"})
  (resolve [n name] {:wit "resolve"}))

(defprotocol IInstanceNetwork
  "wasi:sockets/instance-network"
  {:capability "wasi:sockets/instance-network"}
  (instance-network [n] {:wit "instance-network"}))

(defprotocol ITcpSocket
  "wasi:sockets/tcp — method names are prefixed where they would collide
   with IUdpSocket in this namespace. :wit holds the WIT function name."
  {:capability "wasi:sockets/tcp"}
  (tcp-start-bind [s net addr] {:wit "start-bind"})
  (tcp-finish-bind [s] {:wit "finish-bind"})
  (tcp-start-connect [s net addr] {:wit "start-connect"})
  (tcp-finish-connect [s] {:wit "finish-connect"})
  (tcp-start-listen [s] {:wit "start-listen"})
  (tcp-finish-listen [s] {:wit "finish-listen"})
  (tcp-accept [s] {:wit "accept"})
  (tcp-local-address [s] {:wit "local-address"})
  (tcp-remote-address [s] {:wit "remote-address"})
  (tcp-shutdown [s how] {:wit "shutdown"}))

(defprotocol ITcpListener
  "Language-level listener facet of wasi:sockets/tcp. accept lives on
   ITcpSocket (WASI 0.2 has one tcp-socket resource); this witness makes
   the facet a real protocol."
  {:capability "wasi:sockets/tcp" :facet :listen :facet-of ITcpSocket}
  (tcp-listener [s]))

(defprotocol IUdpSocket
  "wasi:sockets/udp"
  {:capability "wasi:sockets/udp"}
  (udp-start-bind [s net addr] {:wit "start-bind"})
  (udp-finish-bind [s] {:wit "finish-bind"})
  (udp-local-address [s] {:wit "local-address"})
  (udp-remote-address [s] {:wit "remote-address"})
  (udp-send [s buf] {:wit "send"})
  (udp-receive [s] {:wit "receive"}))

(defprotocol INameLookup
  "Language-level DNS facet over INetwork (IMPL-PLAN §1.3), capability
   wasi:sockets/ip-name-lookup. resolve lives on INetwork; this witness
   lets a network value be narrowed to no-DNS by wrapper."
  {:capability "wasi:sockets/ip-name-lookup" :facet :dns :facet-of INetwork}
  (name-lookup [n]))

;; cli — stdin/stdout/stderr are Roots stream fields (IMPL-PLAN §2), not
;; dispatch protocols; the world names those registry entries from the
;; bound roots. The five terminal interfaces are one protocol with a
;; terminal-kind facet (IMPL-PLAN §1.3).
(defprotocol IEnvironment
  "wasi:cli/environment"
  {:capability "wasi:cli/environment"}
  (get-environment [e] {:wit "get-environment"})
  (get-arguments [e] {:wit "get-arguments"})
  (initial-cwd [e] {:wit "initial-cwd"}))

(defprotocol IExit
  "wasi:cli/exit"
  {:capability "wasi:cli/exit"}
  (exit [e code] {:wit "exit"}))

(defprotocol ITerminal
  "The five wasi:cli/terminal-* interfaces are one protocol; they differ
   only in which stream they describe. terminal-kind is the facet.
   The world synthesizer expands to the five WIT names based on which
   stream roots the instance binds (IMPL-PLAN §1.3)."
  {:capability "wasi:cli/terminal-stdin"}
  (terminal-kind [t])
  (get-terminal [t]))

;; http — shapes follow the 0.3 simplification (request/response as values
;; + body sources), IMPL-PLAN §9. IHttpTypes is a data convention, not a
;; dispatch protocol; the resource protocols are IHttpRequest,
;; IHttpResponse, IHttpFields.
(defprotocol IHttpRequest
  "wasi:http/types — an outgoing or incoming request as a value."
  {:capability "wasi:http/types"}
  (request-method [r])
  (request-path [r])
  (request-headers [r])
  (request-body [r]))

(defprotocol IHttpResponse
  "wasi:http/types — a response as a value."
  {:capability "wasi:http/types"}
  (response-status [r])
  (response-headers [r])
  (response-body [r]))

(defprotocol IHttpFields
  "wasi:http/types — a header/trailer field map."
  {:capability "wasi:http/types"}
  (fields-get [f name] {:wit "get"})
  (fields-set [f name vals] {:wit "set"})
  (fields-entries [f] {:wit "entries"}))

(defprotocol IHttpClient
  "wasi:http/outgoing-handler. Method is send-request so it does not
   collide with IHttpHandler's handle; :wit is the WIT name handle."
  {:capability "wasi:http/outgoing-handler"}
  (send-request [c request] {:wit "handle"}))

(defprotocol IHttpHandler
  "wasi:http/incoming-handler — export side. A handler is a plain fn in
   the language; the protocol exists so the world can name the export.
   One method, handle (IMPL-PLAN §1.3)."
  {:capability "wasi:http/incoming-handler"}
  (handle [h request] {:wit "handle"}))

;; provisional (named in IMPL-PLAN §8.1). messaging and runtime-config
;; have registry entries but no named protocol in the plan; they wait.
(defprotocol IKvStore
  "wasi:keyvalue/store (provisional). Method names are prefixed so they
   do not collide with IHttpFields or clojure.core; :wit holds the WIT
   name."
  {:capability "wasi:keyvalue/store"}
  (kv-get [s key] {:wit "get"})
  (kv-set [s key value] {:wit "set"})
  (kv-delete [s key] {:wit "delete"})
  (kv-exists [s key] {:wit "exists"}))

(def protocols
  "Protocol name (keyword, matching the defprotocol var) -> descriptor.
   Tools read this, never source text. Every :capability is a key of
   `capabilities`. :methods lists callable methods (name -> {:wit optional,
   :args vector}). Facets list :facet-of, :facet, :witness, and :facet-methods
   (IDescriptor / INetwork / ITcpSocket methods that belong to the facet)."
  {:IInputStream {:capability "wasi:io/streams"
                  :methods {:read {:wit "read" :args ['s 'len]}
                            :blocking-read {:wit "blocking-read" :args ['s 'len]}
                            :skip {:wit "skip" :args ['s 'len]}
                            :blocking-skip {:wit "blocking-skip" :args ['s 'len]}}}
   :IOutputStream {:capability "wasi:io/streams"
                   :methods {:check-write {:wit "check-write" :args ['s]}
                             :write {:wit "write" :args ['s 'bytes]}
                             :blocking-write-and-flush {:wit "blocking-write-and-flush" :args ['s 'bytes]}
                             :flush {:wit "flush" :args ['s]}
                             :blocking-flush {:wit "blocking-flush" :args ['s]}
                             :write-zeroes {:wit "write-zeroes" :args ['s 'len]}
                             :blocking-write-zeroes-and-flush {:wit "blocking-write-zeroes-and-flush" :args ['s 'len]}
                             :splice {:wit "splice" :args ['s 'src 'len]}
                             :blocking-splice {:wit "blocking-splice" :args ['s 'src 'len]}}}
   :IPollable {:capability "wasi:io/poll"
               :internal-to "vs.io"
               :methods {:ready {:wit "ready" :args ['p]}
                         :block-pollable {:wit "block" :args ['p]}}}
   :IByteSource {:capability "wasi:io/streams"
                 :methods {:read-bytes {:args ['src 'len]}}}
   :IWallClock {:capability "wasi:clocks/wall-clock"
                :methods {:now {:wit "now" :args ['c]}
                          :resolution {:wit "resolution" :args ['c]}}}
   :IMonotonicClock {:capability "wasi:clocks/monotonic-clock"
                     :methods {:monotonic-now {:wit "now" :args ['c]}
                               :monotonic-resolution {:wit "resolution" :args ['c]}}}
   :ISecureRandom {:capability "wasi:random/random"
                   :methods {:get-random-bytes {:wit "get-random-bytes" :args ['r 'len]}
                             :get-random-u64 {:wit "get-random-u64" :args ['r]}}}
   :IInsecureRandom {:capability "wasi:random/insecure"
                     :methods {:get-insecure-random-bytes {:wit "get-insecure-random-bytes" :args ['r 'len]}
                               :get-insecure-random-u64 {:wit "get-insecure-random-u64" :args ['r]}}}
   :IInsecureSeed {:capability "wasi:random/insecure-seed"
                   :methods {:insecure-seed {:wit "insecure-seed" :args ['r]}}}
   :IDescriptor {:capability "wasi:filesystem/types"
                 :methods {:open-at {:wit "open-at" :args ['d 'path 'opts]}
                           :stat-at {:wit "stat-at" :args ['d 'path]}
                           :read-dir {:wit "read-directory" :args ['d]}
                           :create-dir-at {:wit "create-directory-at" :args ['d 'path]}
                           :unlink-at {:wit "unlink-file-at" :args ['d 'path]}
                           :rename-at {:wit "rename-at" :args ['d 'path 'to-d 'to]}
                           :sync {:wit "sync-data" :args ['d]}
                           :readlink-at {:wit "readlink-at" :args ['d 'path]}
                           :set-size-at {:wit "set-size-at" :args ['d 'path 'size]}
                           :set-times-at {:wit "set-times-at" :args ['d 'path 'times]}
                           :read-via-stream {:wit "read-via-stream" :args ['d 'path]}
                           :write-via-stream {:wit "write-via-stream" :args ['d 'path]}}}
   :IReadableDescriptor {:capability "wasi:filesystem/types"
                         :facet :read
                         :facet-of :IDescriptor
                         :witness :readable-descriptor
                         :facet-methods [:open-at :stat-at :read-dir :readlink-at]
                         :methods {:readable-descriptor {:args ['d]}}}
   :IWritableDescriptor {:capability "wasi:filesystem/types"
                         :facet :write
                         :facet-of :IDescriptor
                         :witness :writable-descriptor
                         :facet-methods [:open-at :create-dir-at :unlink-at :rename-at :set-size-at :set-times-at :sync]
                         :methods {:writable-descriptor {:args ['d]}}}
   :IDescriptorStreams {:capability "wasi:filesystem/types"
                        :facet :streams
                        :facet-of :IDescriptor
                        :witness :descriptor-streams
                        :facet-methods [:read-via-stream :write-via-stream]
                        :methods {:descriptor-streams {:args ['d]}}}
   :IPreopens {:capability "wasi:filesystem/preopens"
               :methods {:get-directories {:wit "get-directories" :args ['p]}}}
   :INetwork {:capability "wasi:sockets/network"
              :methods {:tcp-create {:wit "tcp-create" :args ['n 'family]}
                        :udp-create {:wit "udp-create" :args ['n 'family]}
                        :resolve {:wit "resolve" :args ['n 'name]}}}
   :IInstanceNetwork {:capability "wasi:sockets/instance-network"
                      :methods {:instance-network {:wit "instance-network" :args ['n]}}}
   :ITcpSocket {:capability "wasi:sockets/tcp"
                :methods {:tcp-start-bind {:wit "start-bind" :args ['s 'net 'addr]}
                          :tcp-finish-bind {:wit "finish-bind" :args ['s]}
                          :tcp-start-connect {:wit "start-connect" :args ['s 'net 'addr]}
                          :tcp-finish-connect {:wit "finish-connect" :args ['s]}
                          :tcp-start-listen {:wit "start-listen" :args ['s]}
                          :tcp-finish-listen {:wit "finish-listen" :args ['s]}
                          :tcp-accept {:wit "accept" :args ['s]}
                          :tcp-local-address {:wit "local-address" :args ['s]}
                          :tcp-remote-address {:wit "remote-address" :args ['s]}
                          :tcp-shutdown {:wit "shutdown" :args ['s 'how]}}}
   :ITcpListener {:capability "wasi:sockets/tcp"
                  :facet :listen
                  :facet-of :ITcpSocket
                  :witness :tcp-listener
                  :facet-methods [:tcp-accept]
                  :methods {:tcp-listener {:args ['s]}}}
   :IUdpSocket {:capability "wasi:sockets/udp"
                :methods {:udp-start-bind {:wit "start-bind" :args ['s 'net 'addr]}
                          :udp-finish-bind {:wit "finish-bind" :args ['s]}
                          :udp-local-address {:wit "local-address" :args ['s]}
                          :udp-remote-address {:wit "remote-address" :args ['s]}
                          :udp-send {:wit "send" :args ['s 'buf]}
                          :udp-receive {:wit "receive" :args ['s]}}}
   :INameLookup {:capability "wasi:sockets/ip-name-lookup"
                 :facet :dns
                 :facet-of :INetwork
                 :witness :name-lookup
                 :facet-methods [:resolve]
                 :methods {:name-lookup {:args ['n]}}}
   :IEnvironment {:capability "wasi:cli/environment"
                  :methods {:get-environment {:wit "get-environment" :args ['e]}
                            :get-arguments {:wit "get-arguments" :args ['e]}
                            :initial-cwd {:wit "initial-cwd" :args ['e]}}}
   :IExit {:capability "wasi:cli/exit"
           :methods {:exit {:wit "exit" :args ['e 'code]}}}
   :ITerminal {:capability "wasi:cli/terminal-stdin"
               :terminal-interfaces ["wasi:cli/terminal-input"
                                     "wasi:cli/terminal-output"
                                     "wasi:cli/terminal-stdin"
                                     "wasi:cli/terminal-stdout"
                                     "wasi:cli/terminal-stderr"]
               :methods {:terminal-kind {:args ['t]}
                         :get-terminal {:args ['t]}}}
   :IHttpRequest {:capability "wasi:http/types"
                  :methods {:request-method {:args ['r]}
                            :request-path {:args ['r]}
                            :request-headers {:args ['r]}
                            :request-body {:args ['r]}}}
   :IHttpResponse {:capability "wasi:http/types"
                   :methods {:response-status {:args ['r]}
                             :response-headers {:args ['r]}
                             :response-body {:args ['r]}}}
   :IHttpFields {:capability "wasi:http/types"
                 :methods {:fields-get {:wit "get" :args ['f 'name]}
                           :fields-set {:wit "set" :args ['f 'name 'vals]}
                           :fields-entries {:wit "entries" :args ['f]}}}
   :IHttpClient {:capability "wasi:http/outgoing-handler"
                 :methods {:send-request {:wit "handle" :args ['c 'request]}}}
   :IHttpHandler {:capability "wasi:http/incoming-handler"
                  :methods {:handle {:wit "handle" :args ['h 'request]}}}
   :IKvStore {:capability "wasi:keyvalue/store"
              :methods {:kv-get {:wit "get" :args ['s 'key]}
                        :kv-set {:wit "set" :args ['s 'key 'value]}
                        :kv-delete {:wit "delete" :args ['s 'key]}
                        :kv-exists {:wit "exists" :args ['s 'key]}}}})

(def ^:dynamic ^:vs/host-bound *roots*
  "The instance Roots record (IMPL-PLAN §6.3). nil until the host layer
   binds it at instance start. Marked :vs/host-bound: guest code must not
   rebind or alter-var-root it (analyzer enforcement is Phase 3; this
   namespace does not change the analyzer)."
  nil)

;; ── ceilings (type-system unit 4, step 2; docs/type-system/U4-capabilities.md §2.4, §2.7, §2.8) ─────────────────────
;; A ceiling is the most a piece of code may reach: a map from a registry name to true (unrestricted) or a refinement
;; ({:under [path prefixes]} for the filesystem, {:hosts #{names}} for outgoing http), plus constraint keys. Pure data
;; and pure functions: nothing here touches a host. The compile-time check (analyzer.vs, unit 4 steps 3-4) and the
;; runtime checks (the runtime compiler, the resolvers) read ceilings through these functions only.

(def constraint-keys
  "ceiling keys that are not capabilities: constraint key -> the row label it forbids (unit 3's :alloc under
   ^:no-alloc)"
  {:vs/no-alloc :alloc})

(def ^:dynamic ^:vs/host-bound *ceiling*
  "The ceiling in force on this thread. nil until the startup check sets the root (unit 4 step 7, §2.9): a
   nil ceiling means that check did not run, and every check that reads it refuses. A narrowing frame binds it to
   `(narrow *ceiling* C)`, a meet with a constant, so it only ever narrows; bindings are per thread and conveyed to
   the threads a body spawns. Marked :vs/host-bound: guest code must not rebind or alter-var-root it."
  nil)

(def top
  "every registry name -> true: the ceiling of code under no declared ceiling"
  (into {} (map (fn [k] [k true]) (keys capabilities))))

(defn normal-path
  "p as an absolute path with `.`, `..` and empty segments resolved (text only: it does not read the file system, so
   it cannot see a symlink)"
  [p]
  (let [parts (reduce (fn [acc s]
                        (cond (or (= s "") (= s ".")) acc
                              (= s "..") (if (empty? acc) acc (pop acc))
                              :else (conj acc s)))
                      [] (clojure.string/split (str p) #"/"))]
    (str "/" (clojure.string/join "/" parts))))

(defn- under? [p prefix]
  (or (= prefix "/") (= p prefix) (clojure.string/starts-with? p (str prefix "/"))))

(defn- norm-under
  "path prefixes in normal form: each a normal path, none under another, sorted"
  [ps]
  (let [ps (vec (distinct (map normal-path ps)))]
    (vec (sort (filter (fn [p] (not (some (fn [q] (and (not= p q) (under? p q))) ps))) ps)))))

(defn- refinement
  "a ceiling value in normal form: true, or a map of :under (path prefixes) and :hosts (a set of names)"
  [k v]
  (cond (true? v) true
        (and (map? v) (every? (fn [rk] (contains? #{:under :hosts} rk)) (keys v))
             (or (not (contains? v :under)) (and (sequential? (:under v)) (every? string? (:under v))))
             (or (not (contains? v :hosts)) (and (set? (:hosts v)) (every? string? (:hosts v)))))
        (if (contains? v :under) (assoc v :under (norm-under (:under v))) v)
        :else (throw (ex-info (str "ceiling: " (pr-str v) " is not true, {:under [paths]} or {:hosts #{names}} (the value of " k ")")
                              {:code "bad-ceiling" :key k}))))

(defn ceiling
  "The normal form of a ceiling literal: a set of names is shorthand for name -> true. Every key is a registry name
   (`capabilities`) or a constraint key (`constraint-keys`); anything else throws, naming it: an unknown name is
   refused, never ignored."
  [x]
  (let [m (cond (set? x) (into {} (map (fn [k] [k true]) x))
                (map? x) x
                :else (throw (ex-info (str "ceiling: " (pr-str x) " is not a set or a map of capabilities") {:code "bad-ceiling"})))]
    (reduce (fn [out [k v]]
              (cond (contains? constraint-keys k) (if v (assoc out k true) out)
                    (contains? capabilities k) (assoc out k (refinement k v))
                    :else (throw (ex-info (str "ceiling: " (pr-str k) " is not a capability of the registry (vs.cap/capabilities) or a constraint key")
                                          {:code "unknown-capability" :key k}))))
            {} m)))

(defn- no-ceiling! []
  (throw (ex-info "CAP REFUSED: no ceiling in force (the startup check did not run)" {:vs/refused :capability})))

(defn- refine-meet [x y]
  (cond (true? x) y
        (true? y) x
        :else (into {} (map (fn [k]
                              [k (cond (not (contains? x k)) (get y k)
                                       (not (contains? y k)) (get x k)
                                       (= k :under) (let [a (:under x) b (:under y)]
                                                      (norm-under (concat (filter (fn [p] (some (fn [q] (under? p q)) b)) a)
                                                                          (filter (fn [p] (some (fn [q] (under? p q)) a)) b))))
                                       :else (set (filter (fn [h] (contains? (get y k) h)) (get x k))))])
                            (distinct (concat (keys x) (keys y)))))))

(defn narrow
  "The meet of two ceilings (each in normal form): the capabilities in both, each under both refinements (:under keeps
   the prefixes of one that lie under a prefix of the other; :hosts is the intersection), and the constraints of
   either. It only narrows: (narrow a top) is a, and the result is within both. A nil ceiling is no ceiling in force
   and throws; code under no declared ceiling passes `top`."
  [a b]
  (when (or (nil? a) (nil? b)) (no-ceiling!))
  (let [m (reduce (fn [m k] (if (and (string? k) (contains? b k)) (assoc m k (refine-meet (get a k) (get b k))) m))
                  {} (keys a))]
    (reduce (fn [m k] (if (or (get a k) (get b k)) (assoc m k true) m)) m (keys constraint-keys))))

(defn within?
  "true when a row `{:caps #{registry names} :cons #{constraint labels}}` is inside ceiling c: every capability of the
   row is a key of c, and the row carries no label a constraint of c forbids. No ceiling (nil) holds nothing."
  [row c]
  (and (map? c)
       (every? (fn [k] (contains? c k)) (:caps row))
       (not (some (fn [[ck label]] (and (get c ck) (contains? (:cons row) label))) constraint-keys))))

(defn grant->ceiling
  "The ceiling a grant map gives (a grant in vs.host.roots/roots-from-grant's shape): its keys are exactly the
   capabilities the Roots minted from that grant hold (`vs.host.roots/granted-caps`; test/vs/u4_constraints_test.vs
   holds the two equal for every grant field and both carrier families), and :dirs becomes the filesystem's :under at
   the guest paths the program sees. Pure: it mints nothing."
  ([grant] (grant->ceiling grant (or (:family grant) :wasi)))
  ([grant family]
   (let [frame? (= family :frame)
         has? (fn [k] (contains? grant k))
         names (concat
                (when (:dirs grant) ["wasi:filesystem/types" "wasi:filesystem/preopens"])
                (when (:net grant) ["wasi:sockets/network" "wasi:sockets/instance-network" "wasi:sockets/tcp"
                                    "wasi:sockets/tcp-create-socket" "wasi:sockets/udp" "wasi:sockets/udp-create-socket"
                                    "wasi:sockets/ip-name-lookup"])
                (when (and (has? :env) (not frame?)) ["wasi:cli/environment"])
                (when (has? :clock) ["wasi:clocks/wall-clock" "wasi:clocks/monotonic-clock"])
                (when (has? :random) (if frame?
                                       ["wasi:random/random"]
                                       ["wasi:random/random" "wasi:random/insecure" "wasi:random/insecure-seed"]))
                (when (has? :stdio) ["wasi:cli/stdin" "wasi:cli/stdout" "wasi:cli/stderr" "wasi:io/streams"])
                (when (and (has? :stdio) (not frame?))
                  ["wasi:cli/exit" "wasi:cli/terminal-input" "wasi:cli/terminal-output" "wasi:cli/terminal-stdin"
                   "wasi:cli/terminal-stdout" "wasi:cli/terminal-stderr"])
                (when (get-in grant [:http :outgoing]) ["wasi:http/types" "wasi:http/outgoing-handler"]))
         c (into {} (map (fn [k] [k true]) names))]
     (if (:dirs grant)
       (assoc c "wasi:filesystem/types" {:under (norm-under (map (fn [e] (or (:guest (val e)) (key e))) (:dirs grant)))})
       c))))

(defn path-admitted?
  "true when ceiling c admits the filesystem path p: c holds the filesystem, and p (as a normal path) lies under one
   of its :under prefixes when it has any"
  [c p]
  (let [r (get c "wasi:filesystem/types")]
    (cond (nil? r) false
          (or (true? r) (not (contains? r :under))) true
          :else (let [n (normal-path p)] (boolean (some (fn [q] (under? n q)) (:under r)))))))

(defn admit-path!
  "The guard a filesystem call compiles to when its path is not a literal and its ceiling is refined (§2.8): p when
   the ceiling in force admits it, else a refusal thrown before the host call. `call` names the host call for the
   message. Under an unrefined filesystem ceiling (`top`) it is one map read. It normalises text and cannot see a
   symlink: the host's preopens stay the OS-level boundary."
  ([p mode] (admit-path! p mode nil))
  ([p mode call]
   (let [c *ceiling*]
     (when (nil? c) (no-ceiling!))
     (when-not (path-admitted? c p)
       (let [r (get c "wasi:filesystem/types")]
         (throw (if (nil? r)
                  (ex-info (str "CAP REFUSED: " (or call "a filesystem call") " of " (pr-str p)
                                " reaches wasi:filesystem/types outside the ceiling in force")
                           {:vs/refused :capability :capability "wasi:filesystem/types" :path p :mode mode})
                  (ex-info (str "CONSTRAINT REFUSED: " (or call "a filesystem call") " of " (pr-str p)
                                " is outside :under " (pr-str (:under r)))
                           {:vs/refused :constraint :capability "wasi:filesystem/types" :path p :under (:under r) :mode mode})))))
     p)))
