(ns net-wire-stand-in
  "A broker as the network atom's public protocol defines it (eve's doc/network-atoms/WIRE.md), in memory: every route,
   body, answer and status of WIRE.md §2 field for field, and an in-memory object store behind the presigned URLs it
   answers (§8). The oracle of net_wire_dialect_test and of every client test that pins the wire — a client that speaks
   another dialect (root_key / new_root_key in a request, current_root_key, root-change) fails here.

   (wire-broker opts) -> {:fetch f :state s}: f is a config's :fetch (a function [url init] -> {:status :headers
   :body}); s an atom {:atoms {atom-id {:root_key :root_blob :skeleton_blob :skeleton_sha :freelist_sha :freelist_blob
   :root_count :graft_sha :epoch :retired []}} :leases {lease-id {:atom-id :epoch}} :released [] :requests [{:url
   :method :body}] :conflicts n :cas-ok n :cred-fetches n}; (memory-store) + (with-store f store) add the object store.
   opts: :api-key (default \"k\"); :deny-cas — a fn of the parsed cas-root body answering {:reason :detail} to refuse
   the CAS 403 (the broker's write policy, §2), nil to allow; :before-cas — a fn of the state atom run after the body
   is parsed and before the keys are compared."
  (:require [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.base.bin :refer [to-b64 from-b64]]))   ; an object is held as a binary (U4: was a byte string)

;; the object store's origin and bucket: a presigned URL is STORE<sha>?<query> (§5: a key is the bare <sha>)
(def STORE "https://store.test/bucket/")

(defn- ends? [s suffix]
  (let [n (count s) m (count suffix)]
    (and (>= n m) (= suffix (subs s (- n m))))))

(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})

(defn- atom-id-of
  "the :a of /v1/domains/:d/atoms/:a/<op> (§2), nil for a domain route"
  [url]
  (let [i (str/index-of url "/atoms/")]
    (when i
      (let [rest (subs url (+ i 7))
            j (str/index-of rest "/")]
        (if j (subs rest 0 j) rest)))))

(defn- put-some [m k v] (if (nil? v) m (assoc m k v)))

(defn- deref-body
  "§2 deref: root_key, epoch, lease_id, lease_ttl 60 always; each blob field only when it has a value"
  [row lease-id]
  (-> {"root_key" (:root_key row) "epoch" (:epoch row) "lease_id" lease-id "lease_ttl" 60}
      (put-some "root_blob" (:root_blob row))
      (put-some "skeleton_blob" (:skeleton_blob row))
      (put-some "skeleton_sha" (:skeleton_sha row))
      (put-some "freelist_sha" (:freelist_sha row))
      (put-some "freelist_blob" (:freelist_blob row))
      (put-some "root_count" (:root_count row))
      (put-some "graft_sha" (:graft_sha row))))

(defn- conflict-body
  "§2 cas-root's 409: the winner's root and, when it has one, its graft"
  [row]
  (-> {"status" "conflict" "current_key" (:root_key row) "current_epoch" (:epoch row)}
      (put-some "root_blob" (:root_blob row))
      (put-some "skeleton_blob" (:skeleton_blob row))
      (put-some "skeleton_sha" (:skeleton_sha row))
      (put-some "freelist_sha" (:freelist_sha row))
      (put-some "freelist_blob" (:freelist_blob row))
      (put-some "graft_sha" (:graft_sha row))))

(defn memory-store
  "an in-memory object store behind the stand-in's presigned URLs (STORE<sha>?…): {:objects (atom {key bytes}) :log
   (atom [{:method :key}])}"
  []
  {:objects (atom {}) :log (atom [])})

(defn- store-key [url]
  (let [path (first (str/split url #"\?"))]
    (last (str/split path #"/"))))

(defn with-store
  "a :fetch over `broker-fetch` that serves the store's URLs itself: GET (base64 body), HEAD, PUT (a base64 body), DELETE"
  [broker-fetch store]
  (fn [url init]
    (if (str/starts-with? url STORE)
      (let [k (store-key url)
            method (or (:method init) "GET")
            objs (:objects store)]
        (swap! (:log store) conj {:method method :key k})
        (cond
          (= method "PUT") (do (swap! objs assoc k (from-b64 (:body init))) {:status 200 :headers {} :body ""})
          (= method "HEAD") {:status (if (contains? (deref objs) k) 200 404) :headers {} :body ""}
          (= method "DELETE") (do (swap! objs dissoc k) {:status 204 :headers {} :body ""})
          :else (let [o (get (deref objs) k)]
                  (if (nil? o) {:status 404 :headers {} :body ""} {:status 200 :headers {} :body (to-b64 o)}))))
      (broker-fetch url init))))

(defn wire-broker
  [opts]
  (let [state (atom {:atoms {} :leases {} :released [] :requests [] :conflicts 0 :cas-ok 0 :cred-fetches 0 :lease-seq 0})
        good (str "Bearer " (get opts :api-key "k"))
        deny (get opts :deny-cas nil)
        before (get opts :before-cas nil)
        f (fn [url init]
            (let [auth (get (:headers init) "Authorization")
                  body (:body init)
                  req (if (and (string? body) (> (count body) 0)) (json/read-str body) {})
                  aid (atom-id-of url)]
              (swap! state update :requests conj {:url url :method (:method init) :body req})
              (cond
                ;; §1: a missing or invalid credential is 401
                (not= auth good)
                (reply 401 {"error" "Unauthorized"})

                ;; create: an existing atom answers its epoch, a new one is inserted at initial_root_key with epoch 0
                (ends? url "/create")
                (let [existing (get-in (deref state) [:atoms aid])]
                  (if existing
                    (reply 200 {"status" "ok" "epoch" (:epoch existing)})
                    (do (swap! state assoc-in [:atoms aid] {:root_key (get req "initial_root_key") :epoch 0 :retired []})
                        (reply 200 {"status" "ok" "epoch" 0}))))

                ;; deref: 404 {status not-found}; else a fresh reader lease (TTL 60) and the row
                (ends? url "/deref")
                (let [row (get-in (deref state) [:atoms aid])]
                  (if (nil? row)
                    (reply 404 {"status" "not-found"})
                    (let [s (swap! state (fn [m] (let [n (inc (:lease-seq m))]
                                                   (-> m (assoc :lease-seq n)
                                                       (assoc-in [:leases (str "lease-" n)] {:atom-id aid :epoch (:epoch row)})))))]
                      (reply 200 (deref-body row (str "lease-" (:lease-seq s)))))))

                ;; cas-root: old_key against the row's root_key (an unknown atom is created at old_key, then CASed); on
                ;; success the blobs, root_count and graft_sha are stored, the epoch increments, retired_keys queue at it
                (ends? url "/cas-root")
                (do (when before (before state))
                    (let [atom-id (get req "atom_id")
                          old-key (get req "old_key")
                          new-key (get req "new_key")
                          _ (when (nil? (get-in (deref state) [:atoms atom-id]))
                              (swap! state assoc-in [:atoms atom-id] {:root_key old-key :epoch 0 :retired []
                                                                      :root_blob (get req "root_blob")}))
                          row (get-in (deref state) [:atoms atom-id])]
                      (if (= old-key (:root_key row))
                        (let [refusal (when deny (deny req))]
                          (if refusal
                            (reply 403 {"status" "denied" "reason" (or (:reason refusal) "spec-write-denied")
                                        "detail" (or (:detail refusal) "Write denied by the broker's policy")})
                            (let [new-epoch (inc (:epoch row))]
                              (swap! state (fn [m] (-> m (update :cas-ok inc)
                                                       (assoc-in [:atoms atom-id]
                                                                 (-> row
                                                                     (assoc :root_key new-key
                                                                            :root_blob (get req "root_blob")
                                                                            :skeleton_blob (get req "skeleton_blob")
                                                                            :skeleton_sha (get req "skeleton_sha")
                                                                            :freelist_sha (get req "freelist_sha")
                                                                            :freelist_blob (get req "freelist_blob")
                                                                            :root_count (get req "root_count")
                                                                            :graft_sha (get req "graft_sha")
                                                                            :epoch new-epoch)
                                                                     (update :retired into (map (fn [k] [new-epoch k]) (or (get req "retired_keys") []))))))))
                              (reply 200 {"status" "ok" "epoch" new-epoch}))))
                        (do (swap! state update :conflicts inc)
                            (reply 409 (conflict-body row))))))

                ;; release-reader {lease_id}: the lease dropped
                (ends? url "/release-reader")
                (let [lid (get req "lease_id")]
                  (swap! state (fn [m] (-> m (update :released conj lid) (update :leases dissoc lid))))
                  (reply 200 {"status" "ok"}))

                ;; renew-lease {lease_id}: {status ok lease_ttl 60} for a live lease, 404 {status not-found} otherwise
                (ends? url "/renew-lease")
                (if (contains? (:leases (deref state)) (get req "lease_id"))
                  (reply 200 {"status" "ok" "lease_ttl" 60})
                  (reply 404 {"status" "not-found"}))

                ;; presign {keys mode ttl?} -> {urls {hex url} ttl}: ≤ 100 keys, the method each mode signs (§8)
                (ends? url "/presign")
                (let [ks (take 100 (or (get req "keys") []))
                      mode (or (get req "mode") "read")
                      ttl (min (or (get req "ttl") 300) 3600)
                      method (case mode "write" "PUT" "head" "HEAD" "delete" "DELETE" "GET")]
                  (reply 200 {"urls" (into {} (map (fn [h] [h (str STORE h "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Expires=" ttl
                                                                   "&X-Amz-Signature=deadbeef&method=" method)]) ks))
                              "ttl" ttl}))

                ;; credentials {} -> {endpoint bucket region expires_in}: never a key or a secret (§8)
                (ends? url "/credentials")
                (do (swap! state update :cred-fetches inc)
                    (reply 200 {"endpoint" "https://store.test" "bucket" "bucket" "region" "auto" "expires_in" 3600}))

                :else (reply 404 {"error" "Not found"}))))]
    {:fetch f :state state}))
