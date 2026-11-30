(ns shape-list-test
  "C7 / EVK-6: a vector holding a list, {:v [(1 2)]} — one of the four shapes
   VS's block reader could not read back, whoever wrote them (eve's doc/network-atoms/ADAPTERS.md §5, measured 2026-10-17;
   the backend's broker simulator test, A4b, pins them against the real broker). One shape a file: a reader's
   fault ended its program.
   SHAPES is eve's write of it (eve.net.atom/snapshot on babashka),
   VS-SHAPES VS's (vs.net.remote-atom/reset! through a stand-in — that namespace retired; the reader is now vs.atom/at, eve.net.atom: L22/vs_shapes.vs): the same root blob and blocks byte
   for byte (pinned below; VS's store also holds the root blob and the graft), so one read covers both writers. It is
   served to a FRESH reader through a broker and object-store stand-in, so every block is faulted in by key
   (by vs.net.remote-atom's fetch, decoded by eve.net.codec), never resident; the expected answer is {:v [(1 2)]}, as Clojure reads it back.
   WALLED on every builder until work EM6 made eve.net.codec VS's reader (the kernel's block tier, pm_bexc and the
   tier rows deleted, not fixed); PASS since (2026-10-19 10:15 PM ET, main's landed builder 4fdc2474 with EM6's
   libraries). Each builder's reading: vs/test-xfail/eve-kernel/README.md."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [vs.atom :as va]))

;; eve.net.atom/snapshot of the shape on babashka (L22/shapes.clj): base64 bytes — re-minted under ExtCID v3
;; (2026-10-25 ET, C5: the 2026-10-17 rows were v2 images, which the v3 reader keys as garbage — `0100…` → 404)
(def SHAPES
 [
  {:atom "r2" :value "{:v [(1 2)]}" :root-key "e482bf6bf54e9fee1afdce8e1976c5da0b075f5e093a15328fcb6b96c38354a5" :root-blob "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKrTd/GwnocbDzPoNX1rmwjoZ8Swjeex7qvVh1GZ4ac8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" :blocks {"f5fbbdba8b96f4ecb0a728af0e0f05e34e83a86bc4c23393b49c9159a84d4088" "E0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAANHQ0NDQ0NDQE3kRbrTU1NQCAAAAAAAAAAAAAAAAAAAA", "6f0db20cf8a83160b46ff99e1973c919b9ffa488a55bf7572fbc9da0a27c2c8f" "E0AAAAD1+726i5b07LCnKK8ODwXjToOoa8TCM5O0nJFZqE1AiNHQ0NDQ0NDQE3kRbrTU1NQBAAAAAAAAAAAAAAAAAAAA", "767ece28e77d487ae46f4fb3bc827c42b22a7645bd0a65ea2b08047e95792122" "EwIAAABvDbIM+KgxYLRv+Z4Zc8kZuf+kiKVb91cvvJ2gonwsjw==", "8043ba050f991b935dec3d5e20fa0d31a22f6fd4096b4a8a9777bfe579f46d34" "EgAAAAAAAAAAdn7OKOd9SHrkb0+zvIJ8QrIqdkW9CmXqKwgEfpV5ISI=", "2ab4ddfc6c27a1c6c3ccfa0d5f5ae6c23a19f12c2379ec7baaf561d4667869cf" "EgEAAAAAAAAAAQAAAAAAAACAQ7oFD5kbk13sPV4g+g0xoi9v1AlrSoqXd7/lefRtNAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}}
 ])

;; vs.net.remote-atom/reset! of the shape through a stand-in (L22/vs_shapes.vs): base64 bytes — re-minted under
;; ExtCID v3 (2026-10-25 ET, C5), the same root and blocks as eve's byte for byte
(def VS-SHAPES
 [
  {:atom "v2" :value "{:v [(1 2)]}" :root-key "e482bf6bf54e9fee1afdce8e1976c5da0b075f5e093a15328fcb6b96c38354a5" :root-blob "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKrTd/GwnocbDzPoNX1rmwjoZ8Swjeex7qvVh1GZ4ac8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" :blocks {"8043ba050f991b935dec3d5e20fa0d31a22f6fd4096b4a8a9777bfe579f46d34" "EgAAAAAAAAAAdn7OKOd9SHrkb0+zvIJ8QrIqdkW9CmXqKwgEfpV5ISI=", "5abbaa5c755df96e8ad67d1093d9028029df011f9db5d3fdd263b5aee7d3c8b6" "7QEAAADSNLguSnIGH/dfjVGFfifZX4+2dkGMH7wJagjRDhGoXA==", "d234b82e4a72061ff75f8d51857e27d95f8fb676418c1fbc096a08d10e11a85c" "AQAASwACAAAAAAAAAEFqyTX5CYY3pFdG4HyDR0oDAAAAATp2QAAAACq03fxsJ6HGw8z6DV9a5sI6GfEsI3nse6r1YdRmeGnP", "2ab4ddfc6c27a1c6c3ccfa0d5f5ae6c23a19f12c2379ec7baaf561d4667869cf" "EgEAAAAAAAAAAQAAAAAAAACAQ7oFD5kbk13sPV4g+g0xoi9v1AlrSoqXd7/lefRtNAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "6f0db20cf8a83160b46ff99e1973c919b9ffa488a55bf7572fbc9da0a27c2c8f" "E0AAAAD1+726i5b07LCnKK8ODwXjToOoa8TCM5O0nJFZqE1AiNHQ0NDQ0NDQE3kRbrTU1NQBAAAAAAAAAAAAAAAAAAAA", "e482bf6bf54e9fee1afdce8e1976c5da0b075f5e093a15328fcb6b96c38354a5" "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKrTd/GwnocbDzPoNX1rmwjoZ8Swjeex7qvVh1GZ4ac8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "926fd7875813650906b6d8742f7ec1d094d43556b16e1f2ada77913d7d6e7795" "VEZSRwMAAAAAACFZeHGhAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADkgr9r9U6f7hr9zo4ZdsXaCwdfXgk6FTKPy2uWw4NUpQcAAAAHAAAAAAAAACq03fxsJ6HGw8z6DV9a5sI6GfEsI3nse6r1YdRmeGnPWruqXHVd+W6K1n0Qk9kCgCnfAR+dtdP90mO1rufTyLZvDbIM+KgxYLRv+Z4Zc8kZuf+kiKVb91cvvJ2gonwsj3Z+zijnfUh65G9Ps7yCfEKyKnZFvQpl6isIBH6VeSEigEO6BQ+ZG5Nd7D1eIPoNMaIvb9QJa0qKl3e/5Xn0bTTSNLguSnIGH/dfjVGFfifZX4+2dkGMH7wJagjRDhGoXPX7vbqLlvTssKcorw4PBeNOg6hrxMIzk7SckVmoTUCIKrTd/GwnocbDzPoNX1rmwjoZ8Swjeex7qvVh1GZ4ac9au6pcdV35borWfRCT2QKAKd8BH5210/3SY7Wu59PItm8Nsgz4qDFgtG/5nhlzyRm5/6SIpVv3Vy+8naCifCyPdn7OKOd9SHrkb0+zvIJ8QrIqdkW9CmXqKwgEfpV5ISKAQ7oFD5kbk13sPV4g+g0xoi9v1AlrSoqXd7/lefRtNNI0uC5KcgYf91+NUYV+J9lfj7Z2QYwfvAlqCNEOEahc9fu9uouW9OywpyivDg8F406DqGvEwjOTtJyRWahNQIg=", "f5fbbdba8b96f4ecb0a728af0e0f05e34e83a86bc4c23393b49c9159a84d4088" "E0AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAANHQ0NDQ0NDQE3kRbrTU1NQCAAAAAAAAAAAAAAAAAAAA", "767ece28e77d487ae46f4fb3bc827c42b22a7645bd0a65ea2b08047e95792122" "EwIAAABvDbIM+KgxYLRv+Z4Zc8kZuf+kiKVb91cvvJ2gonwsjw=="}}
 ])

(def ^:private objects (atom (into {} (concat (mapcat :blocks SHAPES) (mapcat :blocks VS-SHAPES)))))
(def ^:private rows (atom (into {} (map (fn [s] [(:atom s) {:root-key (:root-key s) :root-blob (:root-blob s) :epoch 1}])
                                        (concat SHAPES VS-SHAPES)))))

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
  ;; why one fresh read covers both writers (a second read of the same blocks would find them resident)
  (doseq [[e v] (map vector SHAPES VS-SHAPES)]
    (is (= (:root-key e) (:root-key v)))
    (is (= (:root-blob e) (:root-blob v)))
    (is (= (:blocks e) (select-keys (:blocks v) (keys (:blocks e)))))))

(deftest a-vector-holding-a-list
  (is (= {:v [(list 1 2)]} (fresh-read "r2"))))
