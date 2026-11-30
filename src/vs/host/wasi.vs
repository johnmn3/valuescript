(ns vs.host.wasi
  "Family A — WASI carriers (wasi-capability-mapping IMPL-PLAN §2).
   deftype carriers over a handle; constructors are not public vars.
   Instances are minted by the private mint-* fns: Roots at instance start,
   a protocol method on an existing carrier (open-at, tcp-create, …), or an
   attenuation wrapper (§7). No fns in vs.cap touch a host."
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

(defn- ensure-dir [tree segs]
  (if (empty? segs)
    (if (= :dir (:type tree)) tree {:type :dir :entries (or (:entries tree) {})})
    (let [k (first segs)
          child (get (:entries tree) k)]
      (if (and child (not= :dir (:type child)))
        tree
        (assoc tree :entries
               (assoc (or (:entries tree) {}) k
                      (ensure-dir (or child {:type :dir :entries {}}) (rest segs))))))))

;; ── directory / stream / clock / … deftypes ──────────────────────────────────

(deftype StreamIn [handle]
  cap/IInputStream
  (read [s len]
    (let [buf (:buf handle)
          v @buf
          n (min len (count v))
          out (subs v 0 n)]
      (reset! buf (subs v n))
      out))
  (blocking-read [s len] (cap/read s len))
  (skip [s len]
    (let [got (cap/read s len)]
      (count got)))
  (blocking-skip [s len] (cap/skip s len))
  cap/IByteSource
  (read-bytes [src len] (cap/read src len)))

(deftype StreamOut [handle]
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
  (blocking-flush [s] (flush s))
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

(deftype Pollable [handle]
  cap/IPollable
  (ready [p] (boolean @(:ready handle)))
  (block-pollable [p]
    (reset! (:ready handle) true)
    true))

(deftype WallClock [handle]
  cap/IWallClock
  (now [c] (or (:now handle) 0))
  (resolution [c] (or (:resolution handle) 1)))

(deftype MonoClock [handle]
  cap/IMonotonicClock
  (monotonic-now [c] (or (:now handle) 0))
  (monotonic-resolution [c] (or (:resolution handle) 1)))

(deftype SecureRandom [handle]
  cap/ISecureRandom
  (get-random-bytes [r len]
    (let [src (or (:counter handle) (atom 0))]
      (vec (repeatedly len (fn []
                             (mod (swap! src inc) 256))))))
  (get-random-u64 [r]
    (let [bs (cap/get-random-bytes r 8)]
      (reduce (fn [a b] (+ (* a 256) b)) 0 bs))))

(deftype InsecureRandom [handle]
  cap/IInsecureRandom
  (get-insecure-random-bytes [r len]
    (let [src (or (:bytes handle) (atom 0))]
      (vec (repeatedly len (fn [] (mod (swap! src inc) 256))))))
  (get-insecure-random-u64 [r]
    (let [bs (cap/get-insecure-random-bytes r 8)]
      (reduce (fn [a b] (+ (* a 256) b)) 0 bs))))

(deftype Seed [handle]
  cap/IInsecureSeed
  (insecure-seed [r] (or (:seed handle) [0 0])))

(deftype TcpSocket [handle]
  cap/ITcpSocket
  (tcp-start-bind [s net addr] (swap! (:state handle) (fn [_] :binding)) addr)
  (tcp-finish-bind [s] (swap! (:state handle) (fn [_] :bound)) :ok)
  (tcp-start-connect [s net addr] (swap! (:state handle) (fn [_] :connecting)) addr)
  (tcp-finish-connect [s] (swap! (:state handle) (fn [_] :connected)) :ok)
  (tcp-start-listen [s] (swap! (:state handle) (fn [_] :listening)) :ok)
  (tcp-finish-listen [s] (swap! (:state handle) (fn [_] :listening)) :ok)
  (tcp-accept [s]
    (TcpSocket. {:family (:family handle) :state (atom :connected) :peer s}))
  (tcp-local-address [s] (or (:local handle) "127.0.0.1:0"))
  (tcp-remote-address [s] (or (:remote handle) "127.0.0.1:0"))
  (tcp-shutdown [s how]
    (swap! (:state handle) (fn [_] :shutdown))
    how)
  cap/ITcpListener
  (tcp-listener [s] s))

(deftype UdpSocket [handle]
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

(deftype Network [handle]
  cap/INetwork
  (tcp-create [n family]
    (let [s (TcpSocket. {:family family :state (atom :created) :net n})]
      (when-let [a (:created handle)] (swap! a conj s))
      s))
  (udp-create [n family]
    (let [s (UdpSocket. {:family family :state (atom :created) :net n})]
      (when-let [a (:created handle)] (swap! a conj s))
      s))
  (resolve [n name]
    (or (get (:dns handle) name)
        [{:name name :addr "127.0.0.1"}]))
  cap/IInstanceNetwork
  (instance-network [n] n)
  cap/INameLookup
  (name-lookup [n] n))

(deftype Environment [handle]
  cap/IEnvironment
  (get-environment [e] (or (:env handle) {}))
  (get-arguments [e] (or (:args handle) []))
  (initial-cwd [e] (or (:cwd handle) "/")))

(deftype Exit [handle]
  cap/IExit
  (exit [e code]
    (reset! (:code handle) code)
    code))

(deftype Terminal [handle]
  cap/ITerminal
  (terminal-kind [t] (or (:kind handle) :stdin))
  (get-terminal [t] (or (:stream handle) t)))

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

(deftype HttpFieldsMap [handle]
  cap/IHttpFields
  (fields-get [f name] (get @(:fields handle) name))
  (fields-set [f name vals]
    (swap! (:fields handle) assoc name vals)
    f)
  (fields-entries [f] (vec @(:fields handle))))

(deftype HttpClient [handle]
  cap/IHttpClient
  (send-request [c request]
    (let [f (or (:send handle)
                (fn [r] (HttpResp. {:status 200 :body (str "echo:" (cap/request-path r))})))]
      (f request))))

(deftype DirDescriptor [handle]
  cap/IDescriptor
  (open-at [d path opts]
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
        (and cur (= :dir (:type cur)) (not want-dir) (not (get opts :file-or-dir)))
        (let [allow (get opts :allow-dir)]
          (if allow
            (DirDescriptor. (lower/inherit handle {:tree tree :segs segs}))
            (DirDescriptor. (lower/inherit handle {:tree tree :segs segs}))))
        :else
        (do
          (when (and (nil? cur) create)
            (swap! tree (fn [t]
                          (update-tree t segs
                                       (fn [_]
                                         (if want-dir
                                           {:type :dir :entries {}}
                                           {:type :file :bytes ""}))))))
          (DirDescriptor. (lower/inherit handle {:tree tree :segs segs}))))))
  (stat-at [d path]
    (let [segs (join-segs (:segs handle) (split-path path))
          node (walk-entries @(:tree handle) segs)]
      (if (nil? node)
        (fail (fs-cap) (fs-cap) "no-entry" (str "no such path: " path))
        {:type (:type node)
         :size (if (= :file (:type node)) (count (or (:bytes node) "")) 0)
         :path path})))
  (read-dir [d]
    (let [node (walk-entries @(:tree handle) (:segs handle))]
      (if (or (nil? node) (not= :dir (:type node)))
        (fail (fs-cap) (fs-cap) "not-directory" "read-dir: not a directory")
        (vec (sort (keys (or (:entries node) {})))))))
  (create-dir-at [d path]
    (let [tree (:tree handle)
          segs (join-segs (:segs handle) (split-path path))
          parent (walk-entries @tree (vec (butlast segs)))
          exists (walk-entries @tree segs)]
      (cond
        (and (seq (vec (butlast segs))) (or (nil? parent) (not= :dir (:type parent))))
        (fail (fs-cap) (fs-cap) "not-directory" (str "create-dir-at: parent is not a directory: " path))
        exists
        (fail (fs-cap) (fs-cap) "exist" (str "create-dir-at: exists: " path))
        :else
        (do (swap! tree (fn [t] (update-tree t segs (fn [_] {:type :dir :entries {}}))))
            path))))
  (unlink-at [d path]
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
            path))))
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
    (let [segs (join-segs (:segs handle) (split-path path))
          node (walk-entries @(:tree handle) segs)]
      (if (or (nil? node) (not= :file (:type node)))
        (fail (fs-cap) (fs-cap) "no-entry" (str "read-via-stream: no such file: " path))
        (StreamIn. {:buf (atom (or (:bytes node) ""))}))))
  (write-via-stream [d path]
    (let [tree (:tree handle)
          segs (join-segs (:segs handle) (split-path path))
          node (walk-entries @tree segs)]
      (when (nil? node)
        (swap! tree (fn [t] (update-tree t segs (fn [_] {:type :file :bytes ""})))))
      (let [node2 (walk-entries @tree segs)]
        (if (not= :file (:type node2))
          (fail (fs-cap) (fs-cap) "is-directory" (str "write-via-stream: is a directory: " path))
          (let [buf (atom (or (:bytes node2) ""))]
            (StreamOut. {:buf buf
                         :commit (fn []
                                   (swap! tree (fn [t]
                                                 (update-tree t segs (fn [n] (assoc n :bytes @buf))))))}))))))
  cap/IReadableDescriptor
  (readable-descriptor [d] d)
  cap/IWritableDescriptor
  (writable-descriptor [d] d)
  cap/IDescriptorStreams
  (descriptor-streams [d] d))

(deftype Preopens [handle]
  cap/IPreopens
  (get-directories [p] (or (:dirs handle) [])))

;; ── private mints (not public vars) ──────────────────────────────────────────

(defn- mint-dir [handle] (DirDescriptor. handle))
(defn- mint-stream-in [handle] (StreamIn. handle))
(defn- mint-stream-out [handle] (StreamOut. handle))
(defn- mint-pollable [handle] (Pollable. handle))
(defn- mint-wall-clock [handle] (WallClock. handle))
(defn- mint-mono-clock [handle] (MonoClock. handle))
(defn- mint-secure-random [handle] (SecureRandom. handle))
(defn- mint-insecure-random [handle] (InsecureRandom. handle))
(defn- mint-seed [handle] (Seed. handle))
(defn- mint-network [handle] (Network. handle))
(defn- mint-tcp-socket [handle] (TcpSocket. handle))
(defn- mint-udp-socket [handle] (UdpSocket. handle))
(defn- mint-environment [handle] (Environment. handle))
(defn- mint-exit [handle] (Exit. handle))
(defn- mint-terminal [handle] (Terminal. handle))
(defn- mint-http-request [handle] (HttpReq. handle))
(defn- mint-http-response [handle] (HttpResp. handle))
(defn- mint-http-fields [handle] (HttpFieldsMap. handle))
(defn- mint-http-client [handle] (HttpClient. handle))
(defn- mint-preopens [handle] (Preopens. handle))

(defn- mint-root-dir
  "Mint a DirDescriptor on a fresh in-memory tree (used by Roots and tests)."
  []
  (DirDescriptor. {:tree (atom {:type :dir :entries {}}) :segs []}))
