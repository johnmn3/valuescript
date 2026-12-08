(ns shape-int64-test
  "C7 / EVK-6: a top-level integer past 32 bits, {:big 4294967296} — one of the four shapes
   VS's block reader could not read back, whoever wrote them (eve's doc/network-atoms/ADAPTERS.md §5, measured 2026-10-17;
   the backend's broker simulator test, A4b, pins them against the real broker). One shape a file: a reader's
   fault ended its program.
   It had no stored form before EM6: both writers refused it (`snapshot: a long outside int32 is not serializable`,
   eve.net.snapshot and vs.net.snapshot — ADAPTERS.md §5 measured {} read back on the network-atoms branch). The
   snapshot stores it now as tag 7 (WIRE.md §7): SHAPES is eve's write of it, VS's write is held to the same root blob
   and key, and a fresh reader reads eve's back.
   WALLED on every builder until work EM6 made eve.net.codec VS's reader (the kernel's block tier, pm_bexc and the
   tier rows deleted, not fixed); PASS since (2026-10-19 10:15 PM ET, main's landed builder 4fdc2474 with EM6's
   libraries). Each builder's reading: vs/test-xfail/eve-kernel/README.md."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.atom :as va]))

;; eve.net.atom/snapshot of the shape on babashka (L22/shapes.clj): base64 bytes. On 2026-10-17 eve's writer refused it
;; ("snapshot: a long outside int32 is not serializable"); since EM6 (2026-10-19 ET) the snapshot stores it as tag 7, its
;; eight bytes little-endian (eve.net.snapshot, WIRE.md §7), and this row is eve's write of it then
;; (re-minted by eve.net.atom/reset! on babashka 2026-12-08 ET for the v2 wire — eve WIRE.md §9: the root key a reference,
;; its XXH3-128 address then the SHA-256 seal it had before; each block keyed by its blob's address)
(def SHAPES
 [
  {:atom "r4" :value "{:big 4294967296}" :root-key "e3f086a9d54f5abdef9b1460b7a38afcce5e3ab9406a5eca41830ef0ca1fa5f6cecd390563479f27c4d06d7b9229e788" :root-blob "UE5TVgEAAAAHAAAA7tsHA2JpZwsAAADu2w8AAAAAAQAAAAAAAAAC" :blocks {"b5e76b7b71fe0432182bcc3de903aa01" "VEZSRwMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADOXjq5QGpeykGDDvDKH6X2zs05BWNHnyfE0G17kinniAAAAAAAAAAAAAAAAAAAAAAC", "e3f086a9d54f5abdef9b1460b7a38afc" "UE5TVgEAAAAHAAAA7tsHA2JpZwsAAADu2w8AAAAAAQAAAAAAAAAC"}}
 ])

;; vs.net.remote-atom/reset! of the shape through a stand-in (L22/vs_shapes.vs, 2026-10-17 ET): base64 bytes
(def VS-SHAPES
 [

 ])
  ;; v4 {:big 4294967296}: VS's writer refuses it — snapshot: a long outside int32 is not serializable: 4294967296

(def ^:private objects (atom (into {} (concat (mapcat :blocks SHAPES) (mapcat :blocks VS-SHAPES)))))
(def ^:private rows (atom (into {} (map (fn [s] [(:atom s) {:root-key (:root-key s) :root-blob (:root-blob s) :epoch 1}])
                                        (concat SHAPES VS-SHAPES)))))

(defn- reply [status m] {:status status :headers {"content-type" "application/json"} :body (json/write-str m)})

(defn- atom-id [url] (second (re-find #"/atoms/(.+)/[^/]+$" url)))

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

(deftest an-integer-past-32-bits
  (testing "VS's write, then a fresh read"
    (let [w (handle "v4")]
      (reset! w {:big 4294967296})
      (is (= {:big 4294967296} (fresh-read "v4")))
      (testing "the same root blob and key eve writes for it"
        (is (= (:root-blob (first SHAPES)) (:root-blob (get @rows "v4"))))
        (is (= (:root-key (first SHAPES)) (:root-key (get @rows "v4")))))))
  (testing "eve's write, read fresh by VS"
    (is (= {:big 4294967296} (fresh-read "r4")))))
