(ns vs.host.frame
  "Family B — frame carriers (wasi-capability-mapping IMPL-PLAN §2) for
   vs.host frame hosts (Node, workerd, browser). Constructors are not
   public vars; mint via the private mint-* fns (Roots, protocol methods,
   attenuation). TimerClock implements both clock protocols; FrameRandom
   is the random family; KvStore is provisional wasi:keyvalue/store."
  (:require [clojure.string :as str]
            [vs.cap :as cap]
            [vs.host.err :as err]
            [vs.host.lower :as lower]))

(defn- fail
  "Host-bridge error shape (IMPL-PLAN section 1.4). Delegates to the
   single vs.host.err/raise (the vs.host answer path uses the same fn)."
  [capability interface code msg]
  (err/raise msg capability interface code nil))

(defn- fs-cap [] "wasi:filesystem/types")

(defn- split-path [path]
  (vec (filter (fn [s] (and s (not= s "") (not= s ".")))
               (str/split (or path "") #"/"))))

(defn- join-segs [prefix segs]
  (vec (concat prefix segs)))

(defn- inherit [handle more]
  (lower/inherit handle more))

(defn- fs-name [handle path]
  (str/join "/" (join-segs (or (:segs handle) []) (split-path (or path "")))))

(defn- hex-bytes [hex]
  (let [digits {\0 0 \1 1 \2 2 \3 3 \4 4 \5 5 \6 6 \7 7
                \8 8 \9 9 \a 10 \b 11 \c 12 \d 13 \e 14 \f 15
                \A 10 \B 11 \C 12 \D 13 \E 14 \F 15}
        s (or hex "")]
    (vec (map (fn [i]
                (+ (* 16 (get digits (nth s i) 0))
                   (get digits (nth s (inc i)) 0)))
              (range 0 (count s) 2)))))

(defn- walk-entries [tree segs]
  (loop [node tree i 0]
    (cond
      (nil? node) nil
      (= i (count segs)) node
      (not= :dir (:type node)) nil
      :else (recur (get (:entries node) (nth segs i)) (inc i)))))

(defn- update-tree [tree segs f]
  (if (empty? segs)
    (f tree)
    (let [k (first segs)
          child (get (:entries tree) k)]
      (assoc tree :entries
             (assoc (or (:entries tree) {}) k
                    (update-tree (or child {:type :dir :entries {}}) (rest segs) f))))))

(deftype FrameStreamIn [handle]
  cap/IInputStream
  (read [s len]
    (let [buf (:buf handle)
          v @buf
          n (min len (count v))
          out (subs v 0 n)]
      (reset! buf (subs v n))
      out))
  (blocking-read [s len] (cap/read s len))
  (skip [s len] (count (cap/read s len)))
  (blocking-skip [s len] (cap/skip s len))
  cap/IByteSource
  (read-bytes [src len] (cap/read src len)))

(deftype FrameStreamOut [handle]
  cap/IOutputStream
  (check-write [s] 4096)
  (write [s bytes]
    (swap! (:buf handle) (fn [b] (str b bytes)))
    (when-let [c (:commit handle)] (c))
    (count bytes))
  (blocking-write-and-flush [s bytes]
    (let [n (cap/write s bytes)]
      (cap/flush s)
      n))
  (flush [s]
    (when-let [c (:commit handle)] (c))
    :ok)
  (blocking-flush [s] (cap/flush s))
  (write-zeroes [s len] (cap/write s (apply str (repeat len "\0"))))
  (blocking-write-zeroes-and-flush [s len]
    (let [n (cap/write-zeroes s len)]
      (cap/flush s)
      n))
  (splice [s src len]
    (let [chunk (cap/read src len)]
      (cap/write s chunk)
      (count chunk)))
  (blocking-splice [s src len] (cap/splice s src len)))

(deftype FrameTcp [handle]
  cap/ITcpSocket
  (tcp-start-bind [s net addr] (swap! (:state handle) (fn [_] :binding)) addr)
  (tcp-finish-bind [s] (swap! (:state handle) (fn [_] :bound)) :ok)
  (tcp-start-connect [s net addr] (swap! (:state handle) (fn [_] :connecting)) addr)
  (tcp-finish-connect [s] (swap! (:state handle) (fn [_] :connected)) :ok)
  (tcp-start-listen [s] (swap! (:state handle) (fn [_] :listening)) :ok)
  (tcp-finish-listen [s] (swap! (:state handle) (fn [_] :listening)) :ok)
  (tcp-accept [s] (FrameTcp. {:family (:family handle) :state (atom :connected) :peer s}))
  (tcp-local-address [s] (or (:local handle) "127.0.0.1:0"))
  (tcp-remote-address [s] (or (:remote handle) "127.0.0.1:0"))
  (tcp-shutdown [s how] (swap! (:state handle) (fn [_] :shutdown)) how)
  cap/ITcpListener
  (tcp-listener [s] s))

(deftype FrameUdp [handle]
  cap/IUdpSocket
  (udp-start-bind [s net addr] (swap! (:state handle) (fn [_] :binding)) addr)
  (udp-finish-bind [s] (swap! (:state handle) (fn [_] :bound)) :ok)
  (udp-local-address [s] (or (:local handle) "127.0.0.1:0"))
  (udp-remote-address [s] (or (:remote handle) "127.0.0.1:0"))
  (udp-send [s buf]
    (swap! (or (:sent handle) (atom [])) conj buf)
    (count (str buf)))
  (udp-receive [s]
    (let [inbox (or (:inbox handle) (atom []))]
      (if (empty? @inbox)
        nil
        (let [v (first @inbox)]
          (swap! inbox (fn [xs] (vec (rest xs))))
          v)))))

(deftype Net [handle]
  cap/INetwork
  (tcp-create [n family]
    (FrameTcp. {:family family :state (atom :created) :net n :family-tag :net}))
  (udp-create [n family]
    (FrameUdp. {:family family :state (atom :created) :net n :family-tag :net}))
  (resolve [n name]
    (or (get (:dns handle) name)
        [{:name name :addr "127.0.0.1"}]))
  cap/IInstanceNetwork
  (instance-network [n] n)
  cap/INameLookup
  (name-lookup [n] n))

(deftype TimerClock [handle]
  cap/IWallClock
  (now [c] (or (:wall handle) 0))
  (resolution [c] (or (:resolution handle) 1))
  cap/IMonotonicClock
  (monotonic-now [c] (or (:mono handle) 0))
  (monotonic-resolution [c] (or (:resolution handle) 1)))

(deftype FrameRandom [handle]
  cap/ISecureRandom
  (get-random-bytes [r len]
    (if (lower/lower? handle :random)
      (vec (take len (hex-bytes (lower/call handle :random-hex [len]))))
      (let [src (or (:counter handle) (atom 0))]
        (vec (repeatedly len (fn [] (mod (swap! src inc) 256)))))))
  (get-random-u64 [r]
    (let [bs (cap/get-random-bytes r 8)]
      (reduce (fn [a b] (+ (* a 256) b)) 0 bs))))

(deftype KvStore [handle]
  cap/IKvStore
  (kv-get [s key]
    (if (lower/lower? handle :kv)
      (lower/call handle :kv-get [key])
      (get @(:store handle) key)))
  (kv-set [s key value]
    (if (lower/lower? handle :kv)
      (do (lower/call handle :kv-put [key value]) s)
      (do (swap! (:store handle) assoc key value) s)))
  (kv-delete [s key]
    (if (lower/lower? handle :kv)
      (do (lower/call handle :kv-delete [key]) s)
      (do (swap! (:store handle) dissoc key) s)))
  (kv-exists [s key]
    (if (lower/lower? handle :kv)
      (some? (lower/call handle :kv-get [key]))
      (contains? @(:store handle) key))))

(deftype HttpReq [handle]
  cap/IHttpRequest
  (request-method [r] (or (:method handle) "GET"))
  (request-path [r] (or (:path handle) "/"))
  (request-headers [r] (or (:headers handle) {}))
  (request-body [r] (or (:body handle) "")))

(deftype HttpResp [handle]
  cap/IHttpResponse
  (response-status [r] (or (:status handle) 200))
  (response-headers [r] (or (:headers handle) {}))
  (response-body [r] (or (:body handle) "")))

(deftype HttpClient [handle]
  cap/IHttpClient
  (send-request [c request]
    (if (lower/lower? handle :fetch)
      (let [url (or (cap/request-path request) "/")
            init {:method (or (cap/request-method request) "GET")
                  :headers (or (cap/request-headers request) {})
                  :body (or (cap/request-body request) "")}
            resp (lower/call handle :fetch [url init])]
        (HttpResp. (inherit handle (if (map? resp) resp {:status 200 :body (str resp)}))))
      (let [f (or (:send handle)
                  (fn [r] (HttpResp. {:status 200 :body (str "echo:" (cap/request-path r))})))]
        (f request)))))

(deftype FsDir [handle]
  cap/IDescriptor
  (open-at [d path opts]
    (if (lower/lower-fs? handle)
      (let [name (fs-name handle path)
            create (boolean (get opts :create))
            cur (lower/call handle :opfs-read [name])]
        (cond
          (and (nil? cur) (not create))
          (fail (fs-cap) (fs-cap) "no-entry" (str "no such path: " path))
          :else
          (do
            (when (and (nil? cur) create)
              (lower/call handle :opfs-write [name ""]))
            (FsDir. (inherit handle {:segs (join-segs (or (:segs handle) []) (split-path path))
                                    :family :fs})))))
      (let [tree (:tree handle)
            here (:segs handle)
            segs (join-segs here (split-path path))
            create (boolean (get opts :create))
            want-dir (boolean (get opts :dir))
            cur (walk-entries @tree segs)]
        (cond
          (and (nil? cur) (not create))
          (fail (fs-cap) (fs-cap) "no-entry" (str "no such path: " path))
          (and cur (not= :dir (:type cur)) want-dir)
          (fail (fs-cap) (fs-cap) "not-directory" (str "not a directory: " path))
          :else
          (do
            (when (and (nil? cur) create)
              (swap! tree (fn [t]
                            (update-tree t segs
                                         (fn [_]
                                           (if want-dir
                                             {:type :dir :entries {}}
                                             {:type :file :bytes ""}))))))
            (FsDir. (inherit handle {:tree tree :segs segs :family :fs})))))))
  (stat-at [d path]
    (if (lower/lower-fs? handle)
      (let [text (lower/call handle :opfs-read [(fs-name handle path)])]
        (if (nil? text)
          (fail (fs-cap) (fs-cap) "no-entry" (str "no such path: " path))
          {:type :file :size (count text) :path path}))
      (let [segs (join-segs (:segs handle) (split-path path))
            node (walk-entries @(:tree handle) segs)]
        (if (nil? node)
          (fail (fs-cap) (fs-cap) "no-entry" (str "no such path: " path))
          {:type (:type node)
           :size (if (= :file (:type node)) (count (or (:bytes node) "")) 0)
           :path path}))))
  (read-dir [d]
    (if (lower/lower-fs? handle)
      (vec (sort (or (lower/call handle :opfs-list []) [])))
      (let [node (walk-entries @(:tree handle) (:segs handle))]
        (if (or (nil? node) (not= :dir (:type node)))
          (fail (fs-cap) (fs-cap) "not-directory" "read-dir: not a directory")
          (vec (sort (keys (or (:entries node) {}))))))))
  (create-dir-at [d path]
    (let [tree (:tree handle)
          segs (join-segs (:segs handle) (split-path path))
          exists (walk-entries @tree segs)]
      (if exists
        (fail (fs-cap) (fs-cap) "exist" (str "create-dir-at: exists: " path))
        (do (swap! tree (fn [t] (update-tree t segs (fn [_] {:type :dir :entries {}}))))
            path))))
  (unlink-at [d path]
    (if (lower/lower-fs? handle)
      (let [name (fs-name handle path)]
        (if (nil? (lower/call handle :opfs-read [name]))
          (fail (fs-cap) (fs-cap) "no-entry" (str "unlink-at: no such path: " path))
          (do (lower/call handle :opfs-delete [name]) path)))
      (let [tree (:tree handle)
            segs (join-segs (:segs handle) (split-path path))
            node (walk-entries @tree segs)]
        (if (nil? node)
          (fail (fs-cap) (fs-cap) "no-entry" (str "unlink-at: no such path: " path))
          (do (swap! tree (fn [t]
                            (if (empty? segs)
                              t
                              (let [p (vec (butlast segs)) k (last segs)]
                                (update-tree t p (fn [n]
                                                   (assoc n :entries (dissoc (or (:entries n) {}) k))))))))
              path)))))
  (rename-at [d path to-d to]
    (let [src-segs (join-segs (:segs handle) (split-path path))
          node (walk-entries @(:tree handle) src-segs)
          other-handle (.-handle to-d)
          same-tree (identical? (:tree handle) (:tree other-handle))]
      (cond
        (nil? node)
        (fail (fs-cap) (fs-cap) "no-entry" (str "rename-at: no such path: " path))
        (not same-tree)
        (fail (fs-cap) (fs-cap) "cross-device" "rename-at: descriptors do not share a tree")
        :else
        (let [dst-segs (join-segs (:segs other-handle) (split-path to))]
          (swap! (:tree handle)
                 (fn [t]
                   (let [t2 (update-tree t dst-segs (fn [_] node))
                         p (vec (butlast src-segs)) k (last src-segs)]
                     (if (empty? src-segs)
                       t2
                       (update-tree t2 p (fn [n]
                                           (assoc n :entries (dissoc (or (:entries n) {}) k))))))))
          [path to]))))
  (sync [d] :ok)
  (readlink-at [d path]
    (let [segs (join-segs (:segs handle) (split-path path))
          node (walk-entries @(:tree handle) segs)]
      (if (nil? node)
        (fail (fs-cap) (fs-cap) "no-entry" (str "readlink-at: no such path: " path))
        (or (:link node) path))))
  (set-size-at [d path size]
    (let [tree (:tree handle)
          segs (join-segs (:segs handle) (split-path path))
          node (walk-entries @tree segs)]
      (if (or (nil? node) (not= :file (:type node)))
        (fail (fs-cap) (fs-cap) "no-entry" (str "set-size-at: no such file: " path))
        (do (swap! tree (fn [t]
                          (update-tree t segs
                                       (fn [n]
                                         (let [b (or (:bytes n) "")
                                               m (if (< size (count b)) (subs b 0 size)
                                                     (apply str b (repeat (- size (count b)) "\0")))]
                                           (assoc n :bytes m))))))
            size))))
  (set-times-at [d path times]
    (let [segs (join-segs (:segs handle) (split-path path))
          node (walk-entries @(:tree handle) segs)]
      (if (nil? node)
        (fail (fs-cap) (fs-cap) "no-entry" (str "set-times-at: no such path: " path))
        (do (swap! (:tree handle) (fn [t] (update-tree t segs (fn [n] (assoc n :times times)))))
            times))))
  (read-via-stream [d path]
    (if (lower/lower-fs? handle)
      (let [text (lower/call handle :opfs-read [(fs-name handle path)])]
        (if (nil? text)
          (fail (fs-cap) (fs-cap) "no-entry" (str "read-via-stream: no such file: " path))
          (FrameStreamIn. (inherit handle {:buf (atom text)}))))
      (let [segs (join-segs (:segs handle) (split-path path))
            node (walk-entries @(:tree handle) segs)]
        (if (or (nil? node) (not= :file (:type node)))
          (fail (fs-cap) (fs-cap) "no-entry" (str "read-via-stream: no such file: " path))
          (FrameStreamIn. {:buf (atom (or (:bytes node) ""))})))))
  (write-via-stream [d path]
    (if (lower/lower-fs? handle)
      (let [name (fs-name handle path)
            existing (or (lower/call handle :opfs-read [name]) "")
            buf (atom existing)
            h handle]
        (FrameStreamOut. (inherit h {:buf buf
                                     :commit (fn []
                                               (lower/call h :opfs-write [name @buf]))})))
      (let [tree (:tree handle)
            segs (join-segs (:segs handle) (split-path path))
            node (walk-entries @tree segs)]
        (when (nil? node)
          (swap! tree (fn [t] (update-tree t segs (fn [_] {:type :file :bytes ""})))))
        (let [node2 (walk-entries @tree segs)]
          (if (not= :file (:type node2))
            (fail (fs-cap) (fs-cap) "is-directory" (str "write-via-stream: is a directory: " path))
            (let [buf (atom (or (:bytes node2) ""))]
              (FrameStreamOut. {:buf buf
                                :commit (fn []
                                          (swap! tree (fn [t]
                                                        (update-tree t segs (fn [n] (assoc n :bytes @buf))))))})))))))
  cap/IReadableDescriptor
  (readable-descriptor [d] d)
  cap/IWritableDescriptor
  (writable-descriptor [d] d)
  cap/IDescriptorStreams
  (descriptor-streams [d] d))

(defn- mint-fs-dir [handle] (FsDir. handle))
(defn- mint-net [handle] (Net. handle))
(defn- mint-http-client [handle] (HttpClient. handle))
(defn- mint-timer-clock [handle] (TimerClock. handle))
(defn- mint-frame-random [handle] (FrameRandom. handle))
(defn- mint-kv-store [handle] (KvStore. handle))
(defn- mint-http-request [handle] (HttpReq. handle))
(defn- mint-http-response [handle] (HttpResp. handle))
(defn- mint-stream-in [handle] (FrameStreamIn. handle))
(defn- mint-stream-out [handle] (FrameStreamOut. handle))
(defn- mint-tcp-socket [handle] (FrameTcp. handle))
(defn- mint-udp-socket [handle] (FrameUdp. handle))

(defn- mint-root-dir
  "Mint an FsDir on a fresh in-memory tree (used by Roots and tests)."
  []
  (FsDir. {:tree (atom {:type :dir :entries {}}) :segs [] :family :fs}))
