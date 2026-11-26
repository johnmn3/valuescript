(ns vs.net.remote-atom
  "vs.net.remote-atom — the network atom (P3): deref / swap! /
   reset! against a broker (vs.net.coordinator) with the root blob the VSNP snapshot
   (vs.net.snapshot) and blobs direct to the object store by presigned URL (vs.net.blob-io; the broker relays small
   JSON only, never a /blob/<sha> endpoint).

   A handle is (remote-atom config): config is the coordinator's {:endpoint :domain-id :atom-id :api-key (:fetch)}
   plus :store — the blob-io config {:presign (:fetch)}, default a presigner over this broker — and :sleep-fn (a
   function of milliseconds; default the host's timer). Its state {:epoch :root-key :value :lease-id :lease-at}.

   deref     — the broker's deref, the snapshot deserialized; the reader lease it answers is HELD on the handle
               (the one held before is released), renewed by renew! when older than LEASE-RENEW-AFTER-MS,
               released by release! and after a swap (P11).
   swap!     — deref, f, the new value's snapshot uploaded under its SHA (the root key) and sent as root_blob,
               cas-root with old_key / new_key / root_count / retired_keys (the old root key); a 409 retries with
               a jittered backoff (min(10·2^n, 2000)·(0.5 + rand) ms, MAX-RETRIES); a 403 throws
               {:type :policy-denied :reason :by} once, no retry. No atom block is built or sent (P6).
   reset!    — swap! with (constantly v).
   THE WIRE IS EVE'S (work EM6: VS's block reader and sealer are eve.net.codec, the kernel's block tier gone). The
   root blob is eve.net.snapshot's VSNP form and every block eve.net.codec's image, the same bytes an eve client
   writes for the value (WIRE.md §7). A deref fetches every block the snapshot names, level by level (the keys an
   image names: eve.net.codec/child-keys; one presign batch a level, each GET checked against its key —
   vs.net.blob-io/fetch-tree, nothing adopted) and DECODES the value (eve.net.snapshot/value-of): the value read is
   materialized, a fresh VS value, never a view of blocks that fault in later. A fetched block is kept on the handle
   (its key is its content). A swap!'s new value is encoded the same way: the snapshot's blocks and the top-level
   map's own (every client rebuilds the same ones, A10); the ones the stored tree the deref read does not hold are
   uploaded with the HEAD dedup, and the ones the old value does not hold are the graft's branch (P7); retired_keys
   names the old root key and every old block the new value no longer reaches. The stored tree is named by the keys
   the store holds its blocks under, never by re-encoding the old value: a value an older writer stored (the image
   before the narrowing) re-encodes to other keys."
  {:vs/lang true}
  (:refer-clojure :exclude [deref swap! reset!])
  (:require [vs.host :as host]
            [vs.net.coordinator :as coord]
            [vs.net.blob-io :as blob-io]
            [vs.net.graft :as graft]
            [vs.net.bytes :as bytes]
            [eve.net.snapshot :as snap]
            [eve.net.codec :as codec]
            [eve.net.bytes :as eb]))

(def MAX-RETRIES 50)
(def BASE-JITTER-MS 10)
(def MAX-JITTER-MS 2000)
(def LEASE-RENEW-AFTER-MS 40000)

(defn remote-atom
  "the handle; creates nothing on the broker (coord/create-atom is the caller's, or the first swap!'s cas-root)"
  [config]
  (let [store (or (:store config) {:presign (coord/presigner config) :fetch (:fetch config)})]
    {:remote-atom true
     :config config
     :store store
     :state (atom {:epoch nil :root-key nil :value nil :lease-id nil :lease-at nil :blocks {}})}))

(defn remote-atom? [x] (and (map? x) (true? (:remote-atom x))))

(defn- sleep! [ra ms]
  (let [f (:sleep-fn (:config ra))]
    (if f (f ms) (host/timer-wait ms))))

(defn- release-lease! [ra lease-id]
  (when lease-id
    (try (coord/release-reader (:config ra) lease-id) (catch Exception _ nil)))
  nil)

(defn- hold-lease!
  "holds the lease a deref answered, releasing the one held before"
  [ra lease-id]
  (let [prev (:lease-id (clojure.core/deref (:state ra)))]
    (when (and prev (not= prev lease-id)) (release-lease! ra prev))
    (clojure.core/swap! (:state ra) assoc :lease-id lease-id :lease-at (System/currentTimeMillis))
    nil))

(defn- snapshot-of
  "the blob's bytes as eve reads them, or nil for an empty, short or foreign blob (VSv1's reading: such an atom is {})"
  [blob]
  (when (and (bytes/byte-string? blob) (>= (bytes/len blob) 8))
    (let [v (bytes/ints blob)]
      (when (= snap/MAGIC (eb/read-u32le v 0)) v))))

(defn- tree-keys
  "the keys of every block reachable from `roots` through `cache` ({key image}, every one held: fetch-tree's answer) —
   the stored tree, by the keys the store holds it under"
  [roots cache]
  (loop [frontier roots seen #{}]
    (let [want (vec (distinct (remove (fn [k] (contains? seen k)) frontier)))]
      (if (empty? want)
        seen
        (recur (mapcat (fn [k] (codec/child-keys (get cache k))) want) (into seen want))))))

(defn- load!
  "the broker's deref: {:dr … :value …}, the state's epoch / root key / value / lease / blocks updated"
  [ra]
  (let [dr (coord/deref-atom (:config ra))
        sv (snapshot-of (:root-blob dr))]
    ;; the lease is held before the snapshot is read, so a blob that fails to decode leaves it to release!
    (hold-lease! ra (:lease-id dr))
    (let [have (:blocks (clojure.core/deref (:state ra)))
          cache (if sv (blob-io/fetch-tree (snap/ref-keys sv) (:store ra) have) have)
          get-block (fn [k] (or (get cache k) (throw (ex-info (str "remote-atom: block " (subs k 0 16) "… not fetched") {:key k}))))
          value (if sv (snap/value-of sv get-block) {})]
      (clojure.core/swap! (:state ra) assoc :epoch (:epoch dr) :root-key (:root-key dr) :value value :blocks cache)
      {:dr dr :value value :blob sv :stored (if sv (tree-keys (snap/ref-keys sv) cache) #{})})))

(defn deref
  "the atom's current value (a map; {} when empty), freshly read from the broker; the lease is held"
  [ra]
  (:value (load! ra)))

(defn cached
  "the value of the last deref / swap!, no network; nil before the first"
  [ra]
  (:value (clojure.core/deref (:state ra))))

(defn release!
  "releases the held lease, if any"
  [ra]
  (let [lid (:lease-id (clojure.core/deref (:state ra)))]
    (release-lease! ra lid)
    (clojure.core/swap! (:state ra) assoc :lease-id nil :lease-at nil)
    nil))

(defn renew!
  "renews the held lease when it is older than LEASE-RENEW-AFTER-MS (or `force?`): :renewed, :fresh, :none, or
   :lost (the broker no longer knows it — a reader then derefs again)"
  ([ra] (renew! ra false))
  ([ra force?]
   (let [s (clojure.core/deref (:state ra))
         lid (:lease-id s)
         now (System/currentTimeMillis)]
     (cond
       (nil? lid) :none
       (and (not force?) (< (- now (or (:lease-at s) 0)) LEASE-RENEW-AFTER-MS)) :fresh
       :else (let [r (coord/renew-lease (:config ra) lid)]
               (if (= "ok" (:status r))
                 (do (clojure.core/swap! (:state ra) assoc :lease-at now) :renewed)
                 ;; a broker without the route (production's Worker) still holds the lease: release it, best-effort
                 (do (release-lease! ra lid)
                     (clojure.core/swap! (:state ra) assoc :lease-id nil :lease-at nil)
                     :lost)))))))

(defn- jitter-ms [attempt]
  (let [base (min (* BASE-JITTER-MS (bit-shift-left 1 (min attempt 20))) MAX-JITTER-MS)]
    (* base (+ 0.5 (rand)))))

(defn- top-blocks
  "the top-level map's own blocks (A10: every client rebuilds the same ones) of the map a VSNP blob names, none for an
   empty one: built from the blob's own entries (eve.net.codec/map-of-bands) — a collection's band the reference the
   blob holds, a scalar's band-of (a string's value block with it) — so no value is encoded again (a swap! encodes its
   new value once, in the snapshot: MEASURED 2026-10-19, eve.net.codec on VS spends ~0.5 MB of slab an entry, which a
   compiled program frees only at an atom's write)"
  [blob]
  (let [es (snap/entries blob)]
    (if (empty? es)
      {}
      (let [pairs (map (fn [[k v]] (if (snap/ref? v) [[k (eb/unhex (second v))] {}] (let [[bd bl] (codec/band-of v)] [[k bd] bl])))
                       es)]
        (apply merge (:blocks (codec/map-of-bands (map first pairs))) (map second pairs))))))

(defn- attempt!
  "one attempt: the broker's answer to the CAS of f's value — {:status \"ok\" :value v} / {:status \"conflict\"
   :graft-sha … :reads bloom} / {:status \"denied\" …}"
  [ra f args]
  (let [{dr :dr old-value :value old-blob :blob stored :stored} (load! ra)
        [new-value reads] (graft/tracking (fn [] (apply f old-value args)))
        {sv :blob new-key :key blocks :blocks} (snap/snapshot new-value)
        new-blocks (merge (top-blocks sv) blocks)
        ;; the old value's blocks: its stored tree (the keys the deref fetched) and its top-level map's own (A10), rebuilt
        old-keys (into stored (keys (if old-blob (top-blocks old-blob) {})))
        retired (vec (sort (remove (fn [k] (contains? new-blocks k)) old-keys)))
        ;; uploaded: every block the stored tree does not hold (a top-level map block the store has, the HEAD dedup skips)
        uploads (remove (fn [[k _]] (contains? stored k)) new-blocks)
        blob (bytes/of-ints sv)
        old-key (:root-key dr)
        ;; the branch (P7): the blocks this swap made — the ones the old value does not hold
        branch (vec (sort (remove (fn [k] (contains? old-keys k)) (keys new-blocks))))
        ;; the graft is advisory (P7: it only spares a backoff): a current key that is not a SHA — a broker or another
        ;; client wrote one — is named as unknown (zeros), never a reason this swap cannot proceed
        gblob (graft/encode {:old-root (when (and (string? old-key) (= 64 (count old-key))) old-key)
                             :new-root new-key :epoch (or (:epoch dr) 0)
                             :timestamp-ms (System/currentTimeMillis)
                             :branch branch :blobs branch :retired retired})
        gsha (blob-io/sha256-hex gblob)]
    ;; every block, the root blob and the graft: a batch (blob-io/upload-all), all of it stored before the CAS names it
    (blob-io/upload-all (:store ra) (concat (map (fn [[k img]] [k (bytes/of-ints img)]) uploads) [[new-key blob] [gsha gblob]]))
    (let [r (coord/cas-root (:config ra) {:old-key old-key :new-key new-key :root-blob blob
                                          :root-count (count new-value) :graft-sha gsha
                                          :retired-keys (into (if (nil? old-key) [] [old-key]) retired)})]
      (if (= "ok" (:status r))
        (do (clojure.core/swap! (:state ra) assoc :epoch (:epoch r) :root-key new-key :value new-value
                                :blocks (merge (:blocks (clojure.core/deref (:state ra))) new-blocks))
            (release! ra)
            {:status "ok" :value new-value})
        (do (release! ra)
            (assoc r :reads reads))))))

(defn graftable?
  "after a 409: did the winner (its graft, named by the broker's graft_sha) change nothing this attempt read? The
   winner's graft is fetched by its key (not adopted: vs.net.blob-io/fetch-raw) and tested against the attempt's read
   Bloom (vs.net.graft/possible?); no graft, or one that cannot be read, answers false (back off)"
  [ra r]
  (let [g (:graft-sha r)]
    (if (or (nil? g) (not (string? g)) (not= 64 (count g)))
      false
      (try (graft/possible? (:reads r) (graft/decode (blob-io/fetch-raw g (:store ra))))
           (catch Exception _ false)))))

(defn swap!
  "the new value after f (and args) — committed on the broker; retries conflicts, throws on a policy deny"
  [ra f & args]
  (loop [attempt 0]
    (when (>= attempt MAX-RETRIES)
      (throw (ex-info (str "swap! failed after " MAX-RETRIES " retries") {:type :retries-exhausted :attempts attempt})))
    (let [r (attempt! ra f args)
          status (:status r)]
      (cond
        (= status "ok") (:value r)
        ;; P7: a winner that changed nothing this attempt read is retried at once (f runs again on its value)
        (= status "conflict") (do (when-not (graftable? ra r) (sleep! ra (jitter-ms attempt))) (recur (inc attempt)))
        (= status "denied") (throw (ex-info (str "swap! denied: " (or (:reason r) "policy rejected"))
                                            {:type :policy-denied :reason (:reason r) :detail (:detail r) :by (:by r)}))
        :else (throw (ex-info (str "swap!: unexpected CAS result " (pr-str status)) {:result r}))))))

(defn reset!
  "sets the atom's value to v (a swap! with (constantly v))"
  [ra v]
  (swap! ra (fn [_] v)))
