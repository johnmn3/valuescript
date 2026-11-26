(ns inspect.cf-sim
  "inspect.cf-sim — the Cloudflare side of `vs inspect`'s simulator, in VS on the native launcher: it plays workerd for
   a program written for a Worker and its Durable Objects (atom.broker's broker/main.vs: the entry Worker forwarding a
   domain's data plane to its Coordinator object by host/do-fetch). INSPECT-SIMULATOR-PLAN U3.

   THE PROCESSES. This program listens on SIM_PORT (vs.http.net's request reader over the net family) and runs the
   program SIM_PROGRAM (a .wasm) as child processes of the native host (vs-aot --host, the proc family, its stdin and
   stdout piped here):
     worker              one, VS_HOST cloudflare-worker — every HTTP request taken here is its `http` event
     <binding>:<name>    a Durable Object, VS_HOST cloudflare-do, started by the first do-fetch that names it; its
                         storage is the native host's sql family over its own SQLite file in SIM_DIR (VS_HOST_SQL), as
                         each object has its own SQLite on Cloudflare
   Each child runs with VS_HOST_UPSTREAM=1: a frame of a family its own native host does not serve comes up its stdout
   (aot/vs-bridge.h THE UPSTREAM), and this program answers it on the child's stdin, as hosts/cloudflare/wasi.mjs's
   ops answer a program under workerd:
     http respond   the answer to the event it names — an HTTP client's, or a do-fetch's (the fetch's value)
     do fetch       the named object's `http` event; its respond is the fetch's answer {status headers body}
     kv             an in-memory namespace per binding (\"\" a Durable Object's own storage)
     analytics      a data point accepted and dropped
     timer alarm    the object's alarm: POST /__vs/alarm delivered to it when due (vs.cf.worker/ALARM-PATH)
   What a request means is the program's: the same program, unchanged, runs here and on Cloudflare.

   THE LOOP. One accept, one read per client connection and one read per child's stdout are in flight together, and
   whichever the host answers first is handled (vs.host/await-any!), so a Worker waiting on a Durable Object never
   holds up the object it waits on. Each event is a unit (rt-unit-begin / rt-unit-end); what lives across events is in
   this namespace's atoms.

   ENVIRONMENT. SIM_PORT (default 9988) · SIM_PROGRAM the program's .wasm · SIM_DIR the objects' databases (default
   .) · VS_AOT the native launcher (default <this tree>/spike/chicory-selfhost/aot/out/vs-aot, from VS_AOT_DIR). The
   children inherit this program's environment (--inherit-env): the program's bindings (EVE_API_KEY, TIGRIS_* …) are
   environment variables, as `System/getenv` reads them under workerd."
  (:require [vs.host :as host]
            [vs.http.net :as hn]
            [vs.net.bytes :as b]
            [vs.cljs.json :as json]
            [clojure.string :as str]))

(def OPS "proc,net,fetch,timer,sql,http,do,kv,analytics")
(def ALARM-PATH "/__vs/alarm")
(def FRAME-OPEN "\u001b_vshost ")
(def FRAME-CLOSE "\u001b\\")

(def -cfg (atom {}))
(def -accept (atom nil))    ; the accept request in flight
(def -bufs (atom {}))       ; client connection -> the bytes it has sent so far
(def -reads (atom {}))      ; read request id -> [:conn c] | [:child name]
(def -closing (atom {}))    ; write request id -> the client connection it answers (closed once written)
(def -discard (atom #{}))   ; request ids whose answers are dropped: writes to a child's stdin
(def -kids (atom {}))       ; child name -> {:id :in :out :buf :role}
(def -pending (atom {}))    ; event id -> {:conn c} | {:child name :rid r :enc e} | {:alarm name}
(def -next (atom 0))
(def -kv (atom {}))         ; [namespace key] -> value
(def -alarms (atom {}))     ; child name -> the time (ms) its alarm is due
(def -timer (atom nil))     ; [rid due]: the timer wait in flight for the earliest alarm

(defn- now [] (System/currentTimeMillis))
(defn- next-id! [] (swap! -next inc))

;; ── UTF-8: an HTTP body's bytes and the events' text ────────────────────────────────────────────────────────────
(def -non-ascii #"[^\x00-\x7f]")

(defn utf8
  "the UTF-8 bytes (a byte string) of the text `s`"
  [s]
  (if (nil? (re-find -non-ascii s))
    s
    (let [n (count s)]
      (loop [i 0 out (transient [])]
        (if (>= i n)
          (b/of-ints (persistent! out))
          (let [c (.charCodeAt s i)]
            (cond
              (< c 0x80) (recur (inc i) (conj! out c))
              (< c 0x800) (recur (inc i) (-> out (conj! (bit-or 0xc0 (bit-shift-right c 6))) (conj! (bit-or 0x80 (bit-and c 63)))))
              (and (>= c 0xd800) (< c 0xdc00) (< (inc i) n))
              (let [d (.charCodeAt s (inc i))
                    cp (+ 0x10000 (bit-shift-left (- c 0xd800) 10) (- d 0xdc00))]
                (recur (+ i 2) (-> out
                                   (conj! (bit-or 0xf0 (bit-shift-right cp 18)))
                                   (conj! (bit-or 0x80 (bit-and (bit-shift-right cp 12) 63)))
                                   (conj! (bit-or 0x80 (bit-and (bit-shift-right cp 6) 63)))
                                   (conj! (bit-or 0x80 (bit-and cp 63))))))
              :else (recur (inc i) (-> out
                                       (conj! (bit-or 0xe0 (bit-shift-right c 12)))
                                       (conj! (bit-or 0x80 (bit-and (bit-shift-right c 6) 63)))
                                       (conj! (bit-or 0x80 (bit-and c 63))))))))))))

(defn- cont [bs i] (let [x (b/at bs i)] (when (= 0x80 (bit-and x 0xc0)) (bit-and x 63))))

(defn utf8-text
  "the text of the UTF-8 bytes `bs` (a byte string), or nil when they are not UTF-8"
  [bs]
  (if (nil? (re-find -non-ascii bs))
    bs
    (let [n (b/len bs)]
      (loop [i 0 out (transient [])]
        (if (>= i n)
          (apply str (map char (persistent! out)))
          (let [x (b/at bs i)
                k (cond (< x 0x80) 1 (= 0xc0 (bit-and x 0xe0)) 2 (= 0xe0 (bit-and x 0xf0)) 3 (= 0xf0 (bit-and x 0xf8)) 4
                        :else 0)
                cs (when (and (pos? k) (<= (+ i k) n)) (mapv (fn [j] (cont bs (+ i j))) (range 1 k)))]
            (cond
              (or (zero? k) (nil? cs) (some nil? cs)) nil
              (= k 1) (recur (inc i) (conj! out x))
              (= k 2) (recur (+ i 2) (conj! out (bit-or (bit-shift-left (bit-and x 31) 6) (nth cs 0))))
              (= k 3) (recur (+ i 3) (conj! out (bit-or (bit-shift-left (bit-and x 15) 12) (bit-shift-left (nth cs 0) 6) (nth cs 1))))
              :else (let [cp (- (bit-or (bit-shift-left (bit-and x 7) 18) (bit-shift-left (nth cs 0) 12)
                                        (bit-shift-left (nth cs 1) 6) (nth cs 2))
                                0x10000)]
                      (recur (+ i 4) (-> out
                                         (conj! (+ 0xd800 (bit-shift-right cp 10)))
                                         (conj! (+ 0xdc00 (bit-and cp 1023)))))))))))))

;; ── the children ─────────────────────────────────────────────────────────────────────────────────────────────────
(defn- log! [name text]
  (when (pos? (count text))
    (doseq [l (str/split-lines text)]
      (when (pos? (count l)) (println (str "[" name "] " l))))))

(defn- send!
  "writes the message `msg` (a map) as one JSON line on child `name`'s stdin"
  [name msg]
  (when-let [k (get (deref -kids) name)]
    (swap! -discard conj (host/request! [:net :write (:in k) (str (json/write-str msg) "\n") "text"]))))

(defn- answer! [name rid v] (when (some? rid) (send! name {"t" "ans" "r" rid "v" v})))
(defn- fail! [name rid why] (when (some? rid) (send! name {"t" "ans" "r" rid "error" why})))

(defn- child-read! [name]
  (swap! -reads assoc (host/net-read-request (:out (get (deref -kids) name)) 65536 :text) [:child name]))

(defn- spawn!
  "starts the program as child `name` in role `role` (its VS_HOST), with `env` over this program's environment"
  [name role env]
  (let [cfg (deref -cfg)
        argv [(:aot cfg) "--host" "--inherit-env" "--env" (str "VS_HOST=" role) "--env" (str "VS_HOST_OPS=" OPS)
              (:program cfg)]
        k (host/proc-open argv {:in :pipe :out :pipe :env (merge {"VS_HOST_UPSTREAM" "1"} env)})]
    (swap! -kids assoc name (assoc k :buf "" :role role))
    (println (str "cf-sim: started " name " (" role ", pid id " (:id k) ")"))
    (child-read! name)
    name))

(defn- db-path [binding name]
  (str (:dir (deref -cfg)) "/" (str/replace (str binding "-" name) #"[^A-Za-z0-9._-]" "_") ".sqlite"))

(defn- url-path
  "the path and query of `url` (an absolute URL, or a path as it is)"
  [url]
  (let [m (re-find #"^[A-Za-z][A-Za-z0-9+.-]*://[^/?#]*(.*)$" url)]
    (if m (let [p (second m)] (if (= p "") "/" (if (str/starts-with? p "?") (str "/" p) p))) url)))

;; ── the clients ──────────────────────────────────────────────────────────────────────────────────────────────────
(defn- write-response!
  "answers client connection `c`: status, headers (a map), the body as text or (b64) base64 text of its bytes"
  [c status headers body b64]
  (swap! -bufs dissoc c)
  (let [bs (if (some? b64) (b/from-b64 b64) (utf8 (or body "")))
        hs (into (vec (remove (fn [[k _]] (contains? #{"content-length" "connection"} (str/lower-case (str k))))
                              (or headers {})))
                 [["Content-Length" (str (b/len bs))] ["Connection" "close"]])
        bytes (hn/response-bytes {:status (long status) :headers hs :body bs})]
    (swap! -closing assoc (host/request! [:net :write c (b/to-b64 bytes) "b64"]) c)))

(defn- request-event
  "the Worker's `http` event of the request map `req` (vs.http.net/read-request), as hosts/cloudflare/wasi.mjs toEvent"
  [id req]
  (let [body (or (:body req) "")
        txt (if (= 0 (b/len body)) "" (utf8-text body))
        q (:query-string req)
        u (str (:uri req) (if q (str "?" q) ""))
        hs (:headers req)
        ev {"t" "http" "id" id "method" (str/upper-case (name (:request-method req))) "url" u
            "href" (str "http://" (get hs "host" "127.0.0.1") u) "headers" hs "body" (or txt "")
            "remote" "127.0.0.1" "cf" nil}]
    (if (nil? txt) (assoc ev "body_b64" (b/to-b64 body)) ev)))

(defn- on-request! [c req]
  (if (contains? (deref -kids) "worker")
    (let [id (next-id!)]
      (swap! -pending assoc id {:conn c})
      (send! "worker" (request-event id req)))
    (write-response! c 503 {"Content-Type" "text/plain"} "cf-sim: the worker is not running\n" nil)))

(defn- on-conn-read! [c m]
  (if (contains? m "error")
    (do (swap! -bufs dissoc c) (host/op! [:net :close c]))
    (let [v (get m "v")]
      (if (get v "eof")
        (do (swap! -bufs dissoc c) (host/op! [:net :close c]))
        (let [buf (b/join [(get (deref -bufs) c "") (b/from-b64 (get v "data"))])
              r (hn/read-request buf)]
          (cond
            (:request r) (do (swap! -bufs dissoc c) (on-request! c (:request r)))
            (:bad r) (write-response! c (:bad r) {"Content-Type" "text/plain"} (str (:bad r) "\n") nil)
            :else (do (swap! -bufs assoc c buf)
                      (swap! -reads assoc (host/net-read-request c 65536 :b64) [:conn c]))))))))

;; ── the frames a child sends up ──────────────────────────────────────────────────────────────────────────────────
(defn- body-for
  "a do-fetch's answer body: base64 text for enc \"b64\", else text"
  [enc body b64]
  (if (= enc "b64")
    (or b64 (b/to-b64 (utf8 (or body ""))))
    (if (some? b64) (or (utf8-text (b/from-b64 b64)) "") (or body ""))))

(defn- on-respond! [id status headers body b64]
  (let [p (get (deref -pending) id)]
    (swap! -pending dissoc id)
    (cond
      (:conn p) (write-response! (:conn p) status headers body b64)
      (:child p) (answer! (:child p) (:rid p) {"status" status "headers" (or headers {}) "body" (body-for (:enc p) body b64)})
      :else nil)))

(defn- on-do-fetch! [from rid [binding name url method headers body enc]]
  (let [kid (str binding ":" name)]
    (when-not (contains? (deref -kids) kid)
      (spawn! kid "cloudflare-do" {"VS_HOST_SQL" (db-path binding name)}))
    (let [id (next-id!)]
      (swap! -pending assoc id {:child from :rid rid :enc enc})
      (send! kid {"t" "http" "id" id "method" (or method "GET") "url" (url-path url) "href" url
                  "headers" (or headers {}) "body" (or body "") "remote" "127.0.0.1" "cf" nil}))))

(defn- kv-op [from verb [ns k v]]
  (let [ns (if (= ns "") (str from "/") ns)
        within (fn [prefix] (sort (keep (fn [[[n key] _]] (when (and (= n ns) (str/starts-with? key (or prefix ""))) key))
                                        (deref -kv))))]
    (case verb
      "get" (get (deref -kv) [ns k])
      "put" (do (swap! -kv assoc [ns k] v) true)
      "delete" (do (swap! -kv dissoc [ns k]) true)
      "list" (vec (within k))
      "listx" {"keys" (mapv (fn [key] {"name" key "metadata" nil}) (within k)) "list_complete" true "cursor" nil}
      (throw (ex-info (str "kv: no verb " verb) {})))))

(defn- on-frame! [from v]
  (let [[rid fam verb & args] v]
    (try
      (cond
        (and (= fam "http") (= verb "respond")) (apply on-respond! args)
        (and (= fam "do") (= verb "fetch")) (on-do-fetch! from rid args)
        (= fam "kv") (answer! from rid (kv-op from verb args))
        (= fam "analytics") (answer! from rid true)
        (and (= fam "timer") (= verb "alarm"))
        (do (swap! -alarms assoc from (+ (now) (long (or (first args) 0)))) (answer! from rid true))
        :else (fail! from rid (str "the simulator serves no op " fam "/" verb)))
      (catch Exception e (fail! from rid (str fam "/" verb ": " (ex-message e)))))))

(defn- on-child-out!
  "files child `name`'s stdout text: its frames handled in order, the text between them logged"
  [name text]
  (loop [buf (str (:buf (get (deref -kids) name)) text)]
    (let [i (str/index-of buf FRAME-OPEN)]
      (if (nil? i)
        (let [e (str/last-index-of buf "\u001b")
              keep (if (and (some? e) (< (- (count buf) e) (count FRAME-OPEN))) e (count buf))]
          (log! name (subs buf 0 keep))
          (swap! -kids assoc-in [name :buf] (subs buf keep)))
        (let [j (str/index-of buf FRAME-CLOSE (+ i (count FRAME-OPEN)))]
          (log! name (subs buf 0 i))
          (if (nil? j)
            (swap! -kids assoc-in [name :buf] (subs buf i))
            (do (on-frame! name (json/read-str (subs buf (+ i (count FRAME-OPEN)) j)))
                (recur (subs buf (+ j (count FRAME-CLOSE)))))))))))

(defn- on-child-read! [name m]
  (let [v (get m "v")]
    (if (or (contains? m "error") (get v "eof"))
      (do (println (str "cf-sim: " name " ended" (when (contains? m "error") (str ": " (get m "error")))))
          (swap! -kids dissoc name)
          (doseq [[id p] (deref -pending)]
            (when (= (:child p) name) (swap! -pending dissoc id))))
      (do (on-child-out! name (get v "data"))
          (when (contains? (deref -kids) name) (child-read! name))))))

;; ── alarms ───────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- arm-timer! []
  (let [due (reduce min Long/MAX_VALUE (vals (deref -alarms)))
        t (deref -timer)]
    (when (and (< due Long/MAX_VALUE) (or (nil? t) (< due (second t))))
      (reset! -timer [(host/request! [:timer :wait (max 0 (- due (now)))]) due]))))

(defn- fire-alarms! []
  (reset! -timer nil)
  (let [t (now)]
    (doseq [[name due] (deref -alarms)]
      (when (<= due t)
        (swap! -alarms dissoc name)
        (when (contains? (deref -kids) name)
          (let [id (next-id!)]
            (swap! -pending assoc id {:alarm name})
            (send! name {"t" "http" "id" id "method" "POST" "url" ALARM-PATH "href" (str "http://do" ALARM-PATH)
                         "headers" {} "body" "" "remote" "127.0.0.1" "cf" nil})))))))

;; ── the loop ─────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- step! [lh]
  (let [acc (deref -accept)
        t (deref -timer)
        rids (cond-> (-> [acc] (into (keys (deref -reads))) (into (keys (deref -closing))) (into (deref -discard)))
               t (conj (first t)))
        [rid msg] (host/await-any! rids)]
    (cond
      (= rid acc)
      (do (reset! -accept (host/net-accept-request lh))
          (when-not (contains? msg "error")
            (let [c (long (get msg "v"))]
              (swap! -bufs assoc c "")
              (swap! -reads assoc (host/net-read-request c 65536 :b64) [:conn c]))))
      (contains? (deref -reads) rid)
      (let [[kind x] (get (deref -reads) rid)]
        (swap! -reads dissoc rid)
        (if (= kind :conn) (on-conn-read! x msg) (on-child-read! x msg)))
      (contains? (deref -closing) rid)
      (let [c (get (deref -closing) rid)]
        (swap! -closing dissoc rid)
        (host/op! [:net :close c]))
      (contains? (deref -discard) rid)
      (do (swap! -discard disj rid)
          (when (contains? msg "error") (println (str "cf-sim: a write to a child failed: " (get msg "error")))))
      (and t (= rid (first t))) (fire-alarms!)
      :else nil)
    (arm-timer!)))

(defn run!
  "serves until the host closes the bridge"
  []
  (let [env (fn [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
        aot (env "VS_AOT" (str (env "VS_AOT_DIR" "spike/chicory-selfhost/aot/out") "/vs-aot"))
        program (env "SIM_PROGRAM" nil)
        port (parse-long (env "SIM_PORT" "9988"))]
    (when (nil? program) (throw (ex-info "cf-sim: SIM_PROGRAM names no program (.wasm)" {})))
    (reset! -cfg {:aot aot :program program :dir (env "SIM_DIR" ".")})
    (let [l (host/net-listen "127.0.0.1" port)
          lh (:handle l)]
      (println (str "cf-sim: listening on http://127.0.0.1:" (:port l) " — " program))
      (spawn! "worker" "cloudflare-worker" {})
      (reset! -accept (host/net-accept-request lh))
      (loop []
        (let [m (vs.core/rt-unit-begin)]
          (try (step! lh) (catch Exception e (vs.core/rt-unit-end m) (throw e)))
          (vs.core/rt-unit-end m))
        (recur)))))

(run!)
