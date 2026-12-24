(ns shape-vector-test
  "C7 / EVK-6: a vector holding a vector, {:v [[1]]} — one of the four shapes
   VS's block reader could not read back, whoever wrote them (eve's doc/network-atoms/ADAPTERS.md §5, measured 2026-10-17;
   the backend's broker simulator test, A4b, pins them against the real broker). One shape a file: a reader's
   fault ended its program.
   SHAPES is eve's write of it (eve.net.atom/snapshot on babashka),
   VS's own write of it (vs.atom/net-reset!) must name the same root key, so one read covers both writers. It is
   served to a FRESH reader through a broker and object-store stand-in, so every block is faulted in by key
   (the kernel's by-content fault, served by vs.base.net.tree), never resident; the expected answer is {:v [[1]]}, as Clojure reads it back.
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
  {:atom "r3" :value "{:v [[1]]}" :root-key "e22e6bb36437b8cfa975b9c5859b6fc7b6fbebb257b3110b6e868dfdb63d67fc0a2198ddaf66faad532805b82e8b16bd" :root-blob "UE5TVgEAAAAFAAAA7tsHAXZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMAAQAAAAAAAABn2Gy8X5j/YxRAElOPcOB4+jeRxx6ejFGMknEAMolDIsAVtPnDnrR6z2iNOZ0ZFMMBAAAAAg==" :blocks {"b12da50bea28c3d604b45a9af8982f80" "EgEAAAAAAAAAAQAAAAAAAAA7mAnjZrH/WQIv34jDC+sz4t/uP+pnzhV3wfJp9PC4eAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA5bQfuo0KHVz/Ab+DkR1UrgEAAAAC", "ba03a893ef33a55ed2bebcc041f3b3c3" "EgAAAAAAAAAA9Wo51Xvp9hTKkx0WVgl+prAX3Z7mhSISyLbIi8KyPsGxLaUL6ijD1gS0Wpr4mC+AAQAAAAI=", "c015b4f9c39eb47acf688d399d1914c3" "EgEAAAAAAAAAAQAAAAAAAACjapOb/zVDV7f5DXO6h1x67R4cyWkM2JwLinTbXHMuVgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAugOok+8zpV7SvrzAQfOzwwEAAAAC", "e22e6bb36437b8cfa975b9c5859b6fc7" "UE5TVgEAAAAFAAAA7tsHAXZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMAAQAAAAAAAABn2Gy8X5j/YxRAElOPcOB4+jeRxx6ejFGMknEAMolDIsAVtPnDnrR6z2iNOZ0ZFMMBAAAAAg==", "e499cc7a9fd58b551d9115b20b61ddc8" "VEZSRwMAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAC2++uyV7MRC26Gjf22PWf8CiGY3a9m+q1TKAW4LosWvQQAAAAEAAAAAAAAADuYCeNmsf9ZAi/fiMML6zPi3+4/6mfOFXfB8mn08Lh4Z9hsvF+Y/2MUQBJTj3DgePo3kccenoxRjJJxADKJQyKjapOb/zVDV7f5DXO6h1x67R4cyWkM2JwLinTbXHMuVvVqOdV76fYUypMdFlYJfqawF92e5oUiEsi2yIvCsj7BO5gJ42ax/1kCL9+IwwvrM+Lf7j/qZ84Vd8HyafTwuHhn2Gy8X5j/YxRAElOPcOB4+jeRxx6ejFGMknEAMolDIqNqk5v/NUNXt/kNc7qHXHrtHhzJaQzYnAuKdNtccy5W9Wo51Xvp9hTKkx0WVgl+prAX3Z7mhSISyLbIi8KyPsEAAAAAAg==", "e5b41fba8d0a1d5cff01bf83911d54ae" "EgAAAAAAAAAA0dDQ0NDQ0NATeRFutNTU1AEAAAAAAAAAAAAAAAAAAAAAAAAAAg=="}}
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
    (let [w (handle "v3")]
      (va/net-reset! w (read-string (:value e)))
      (is (= (:root-key e) (:root-key (get @rows "v3"))))
      (is (= (:root-blob e) (:root-blob (get @rows "v3")))))))

(deftest a-vector-holding-a-vector
  (is (= {:v [[1]]} (fresh-read "r3"))))
