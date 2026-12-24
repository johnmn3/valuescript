(ns shape-map-test
  "C7 / EVK-6: a vector holding a map, {:v [{:x nil}]} — one of the four shapes
   VS's block reader could not read back, whoever wrote them (eve's doc/network-atoms/ADAPTERS.md §5, measured 2026-10-17;
   the backend's broker simulator test, A4b, pins them against the real broker). One shape a file: a reader's
   fault ended its program.
   SHAPES is eve's write of it (eve.net.atom/snapshot on babashka),
   VS's own write of it (vs.atom/net-reset!) must name the same root key, so one read covers both writers. It is
   served to a FRESH reader through a broker and object-store stand-in, so every block is faulted in by key
   (the kernel's by-content fault, served by vs.base.net.tree), never resident; the expected answer is {:v [{:x nil}]}, as Clojure reads it back.
   WALLED on every builder until work EM6 made eve.net.codec VS's reader (the kernel's block tier, pm_bexc and the
   tier rows deleted, not fixed); PASS since (2026-10-19 10:15 PM ET, main's landed builder 4fdc2474 with EM6's
   libraries). Each builder's reading: vs/test-xfail/eve-kernel/README.md."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.net.bytes :as eb]
            [vs.atom :as va]))

;; eve.net.atom/reset! of the shape (re-minted on babashka 2026-12-08 ET for the v2 wire — eve WIRE.md §9: the root
;; key a reference, its XXH3-128 address then the SHA-256 seal it had before; each block keyed by its blob's address,
;; the blob its image and its route trailer), eve at vendor/eve/PIN with the network tree (2026-12-05 ET): base64
;; bytes — re-minted when the whole-image reference was deleted (a 256-byte entry now restarts the atom at genesis):
;; the root blob holds the kernel's 64-byte slot naming the root block by content, the blocks are the kernel's
(def SHAPES
 [
  {:atom "r1" :value "{:v [{:x nil}]}" :root-key "998efab410d19d5f633f418f76c87f9cffd05003871a327228ddcce102c1169ca8cfdfd2078676d6e72f15dee241ee42" :root-blob "UE5TVgEAAAAFAAAA7tsHAXZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMAAQAAAAAAAABI3G4Fib8PSxSIlFixT9hYsL86oYcXhXoUewipbStymZS9JXLKXnqdueXTYHq66csBAAAAAg==" :blocks {"3c79dc3415458a9c824b7c77fbb5d159" "EgAAAAAAAAAALg/4i6jOEpHbU1wzqa1xwARbX/miMRtLWZz0xBK6Zzt8dyCFtJVDL35rJ9FVenfUAQAAAAI=", "7c772085b495432f7e6b27d1557a77d4" "7QEAAAB2Ya1veNlXrEudu5pFn7/d7BwvrgLeH5jhlj6HDbHjTLCdDG+dQ3SIWuLE7Vef9+UBAAAAAg==", "8695ec3833ebad0bcd045b427c88c4e3" "VEZSRwMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD/0FADhxoycijdzOECwRacqM/f0geGdtbnLxXe4kHuQgQAAAAEAAAAAAAAAAeFKMr/4CblNaym4lWfz8Fp7nYUJc8DBblNZAl4+Ur8Lg/4i6jOEpHbU1wzqa1xwARbX/miMRtLWZz0xBK6ZztI3G4Fib8PSxSIlFixT9hYsL86oYcXhXoUewipbStymXZhrW942VesS527mkWfv93sHC+uAt4fmOGWPocNseNMB4Uoyv/gJuU1rKbiVZ/PwWnudhQlzwMFuU1kCXj5SvwuD/iLqM4SkdtTXDOprXHABFtf+aIxG0tZnPTEErpnO0jcbgWJvw9LFIiUWLFP2FiwvzqhhxeFehR7CKltK3KZdmGtb3jZV6xLnbuaRZ+/3ewcL64C3h+Y4ZY+hw2x40wAAAAAAg==", "94bd2572ca5e7a9db9e5d3607abae9cb" "EgEAAAAAAAAAAQAAAAAAAAAHhSjK/+Am5TWspuJVn8/Bae52FCXPAwW5TWQJePlK/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPHncNBVFipyCS3x3+7XRWQEAAAAC", "998efab410d19d5f633f418f76c87f9c" "UE5TVgEAAAAFAAAA7tsHAXZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMAAQAAAAAAAABI3G4Fib8PSxSIlFixT9hYsL86oYcXhXoUewipbStymZS9JXLKXnqdueXTYHq66csBAAAAAg==", "b09d0c6f9d4374885ae2c4ed579ff7e5" "AQAASwAAIAAAAAAAAO3vEIX2/kAlVC8rWSTz9vADAAAAATp4QAAAAOrq6urq6urq7u7u7u7u7u4AAAAAAAAAAAAAAAAAAAAAAAAAAAI="}}
 ])

;; the store answers a GET with the object's bytes (eve.net.blobs asks for :as :bytes), so the recorded base64 is read
;; here, once. MEASURED before (2026-12-24): a base64 answer gave "blob address mismatch" at the first block fetched
(def ^:private objects
  (atom (into {} (mapcat (fn [s] (map (fn [[k b]] [k (eb/from-b64 b)]) (:blocks s))) SHAPES))))
(def ^:private rows (atom (into {} (map (fn [s] [(:atom s) {:root-key (:root-key s) :root-blob (:root-blob s) :epoch 1}])
                                        SHAPES))))

(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})

(defn- atom-id [url] (second (re-find #"/atoms/([^/]+)/" url)))

(defn- broker
  "deref, cas-root and release-reader over `rows`: the shapes above at epoch 1, and what a write here stores"
  [url init]
  (let [id (atom-id url)
        body (let [b (:body init)] (if (and (string? b) (pos? (count b))) (json/read-str b) {}))
        row (get @rows id)]
    (cond
      (str/ends-with? url "/deref")
      (reply 200 (cond-> {"root_key" (:root-key row) "epoch" (or (:epoch row) 0) "lease_id" (str "lease-" id) "lease_ttl" 60}
                   (:root-blob row) (assoc "root_blob" (:root-blob row))))
      (str/ends-with? url "/cas-root")
      (if (= (get body "old_key") (:root-key row))
        (let [e (inc (or (:epoch row) 0))]
          (swap! rows assoc id {:root-key (get body "new_key") :root-blob (get body "root_blob") :epoch e})
          (reply 200 {"status" "ok" "epoch" e}))
        (reply 409 {"status" "conflict" "current_key" (:root-key row) "current_epoch" (:epoch row)}))
      :else (reply 200 {"status" "ok"}))))

(def ^:private store
  {:presign (fn [mode shas] (into {} (map (fn [k] [k (str "https://store.example/bkt/" k)]) shas)))
   :fetch (fn [url init]
            (let [k (last (str/split (first (str/split url #"\?")) #"/"))
                  method (or (:method init) "GET")]
              (cond
                (= method "PUT") (do (swap! objects assoc k (:body init)) {:status 200 :headers {} :body ""})
                (= method "HEAD") {:status (if (contains? @objects k) 200 404) :headers {} :body ""}
                :else (let [o (get @objects k)] (if (nil? o) {:status 404 :headers {} :body ""} {:status 200 :headers {} :body o})))))})

(defn- request
  "the stand-in broker and store as eve.net's platform request ({:method :url :headers :body …} → {:status :headers
   :body}): the store's URLs to its fetch, the broker's /presign to the store's presigner, the rest to the broker"
  [req]
  (let [url (:url req) init {:method (:method req) :headers (:headers req) :body (:body req)}]
    (cond
      (str/starts-with? url "https://store.example/") ((:fetch store) url init)
      (str/ends-with? url "/presign")
      (let [b (let [x (:body req)] (if (and (string? x) (pos? (count x))) (json/read-str x) {}))]
        (reply 200 {"urls" ((:presign store) (get b "mode") (get b "keys")) "ttl" 300}))
      :else (broker url init))))

(defn- handle [id]
  (va/at {:rung :net :endpoint "https://broker.example" :domain-id "d1" :name id :api-key "k"
          :platform {:request request :sleep (fn [_] nil) :now-ms (fn [] 0) :seed 1}}))

(defn- fresh-read [id]
  (let [a (handle id)]
    (try (deref a) (finally (va/release! a)))))

(deftest both-writers-write-the-same-bytes
  ;; why one fresh read covers both writers: VS's write of the shape names the same root key — the root blob's
  ;; SHA, its slot the root block's key, every block under it named by its content
  (doseq [e SHAPES]
    (let [w (handle "v1")]
      (va/net-reset! w (read-string (:value e)))
      (is (= (:root-key e) (:root-key (get @rows "v1"))))
      (is (= (:root-blob e) (:root-blob (get @rows "v1")))))))

(deftest a-vector-holding-a-map
  (is (= {:v [{:x nil}]} (fresh-read "r1"))))
