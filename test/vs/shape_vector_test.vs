(ns shape-vector-test
  "C7 / EVK-6: a vector holding a vector, {:v [[1]]} — one of the four shapes
   VS's block reader could not read back, whoever wrote them (eve's doc/network-atoms/ADAPTERS.md §5, measured 2026-10-17;
   the backend's broker simulator test, A4b, pins them against the real broker). One shape a file: a reader's
   fault ended its program.
   SHAPES is eve's write of it (eve.net.atom/snapshot on babashka),
   VS-SHAPES VS's (vs.net.remote-atom/reset! through a stand-in — that namespace retired; the reader is now vs.atom/at, eve.net.atom: L22/vs_shapes.vs): the same root blob and blocks byte
   for byte (pinned below; VS's store also holds the root blob and the graft), so one read covers both writers. It is
   served to a FRESH reader through a broker and object-store stand-in, so every block is faulted in by key
   (by vs.net.remote-atom's fetch, decoded by eve.net.codec), never resident; the expected answer is {:v [[1]]}, as Clojure reads it back.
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
  {:atom "r3" :value "{:v [[1]]}" :root-key "b364c0016c6d278aa1c0d2b0be42a7a641393646e251df2220e2fe0bb2e8f4ec" :root-blob "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAZ9hsvF+Y/2MUQBJTj3DgePo3kccenoxRjJJxADKJQyIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" :blocks {"3b9809e366b1ff59022fdf88c30beb33e2dfee3fea67ce1577c1f269f4f0b878" "EgAAAAAAAAAA0dDQ0NDQ0NATeRFutNTU1AEAAAAAAAAAAAAAAAAAAAA=", "f56a39d57be9f614ca931d1656097ea6b017dd9ee6852212c8b6c88bc2b23ec1" "EgEAAAAAAAAAAQAAAAAAAAA7mAnjZrH/WQIv34jDC+sz4t/uP+pnzhV3wfJp9PC4eAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "a36a939bff354357b7f90d73ba875c7aed1e1cc9690cd89c0b8a74db5c732e56" "EgAAAAAAAAAA9Wo51Xvp9hTKkx0WVgl+prAX3Z7mhSISyLbIi8KyPsE=", "67d86cbc5f98ff63144012538f70e078fa3791c71e9e8c518c92710032894322" "EgEAAAAAAAAAAQAAAAAAAACjapOb/zVDV7f5DXO6h1x67R4cyWkM2JwLinTbXHMuVgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}}
 ])

;; vs.net.remote-atom/reset! of the shape through a stand-in (L22/vs_shapes.vs): base64 bytes — re-minted under
;; ExtCID v3 (2026-10-25 ET, C5), the same root and blocks as eve's byte for byte
(def VS-SHAPES
 [
  {:atom "v3" :value "{:v [[1]]}" :root-key "b364c0016c6d278aa1c0d2b0be42a7a641393646e251df2220e2fe0bb2e8f4ec" :root-blob "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAZ9hsvF+Y/2MUQBJTj3DgePo3kccenoxRjJJxADKJQyIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" :blocks {"e7d731dda7143d26a73a66f07b16f1eac53a9b773779cd13a961f0584886413a" "AQAASwACAAAAAAAAAEFqyTX5CYY3pFdG4HyDR0oDAAAAATp2QAAAAGfYbLxfmP9jFEASU49w4Hj6N5HHHp6MUYyScQAyiUMi", "783ac687c5b657c8b1e61172364f033c7bce3d08fc22e38626c101185445749f" "7QEAAADn1zHdpxQ9Jqc6ZvB7FvHqxTqbdzd5zROpYfBYSIZBOg==", "3b9809e366b1ff59022fdf88c30beb33e2dfee3fea67ce1577c1f269f4f0b878" "EgAAAAAAAAAA0dDQ0NDQ0NATeRFutNTU1AEAAAAAAAAAAAAAAAAAAAA=", "f56a39d57be9f614ca931d1656097ea6b017dd9ee6852212c8b6c88bc2b23ec1" "EgEAAAAAAAAAAQAAAAAAAAA7mAnjZrH/WQIv34jDC+sz4t/uP+pnzhV3wfJp9PC4eAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "a36a939bff354357b7f90d73ba875c7aed1e1cc9690cd89c0b8a74db5c732e56" "EgAAAAAAAAAA9Wo51Xvp9hTKkx0WVgl+prAX3Z7mhSISyLbIi8KyPsE=", "67d86cbc5f98ff63144012538f70e078fa3791c71e9e8c518c92710032894322" "EgEAAAAAAAAAAQAAAAAAAACjapOb/zVDV7f5DXO6h1x67R4cyWkM2JwLinTbXHMuVgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "b364c0016c6d278aa1c0d2b0be42a7a641393646e251df2220e2fe0bb2e8f4ec" "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAZ9hsvF+Y/2MUQBJTj3DgePo3kccenoxRjJJxADKJQyIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "3754dfc54e2e7308ed95795494f39a6b75728d5b8f085724d8cd32fc449cdd09" "VEZSRwMAAAAAAFRZeHGhAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACzZMABbG0niqHA0rC+QqemQTk2RuJR3yIg4v4Lsuj07AYAAAAGAAAAAAAAADuYCeNmsf9ZAi/fiMML6zPi3+4/6mfOFXfB8mn08Lh4Z9hsvF+Y/2MUQBJTj3DgePo3kccenoxRjJJxADKJQyJ4OsaHxbZXyLHmEXI2TwM8e849CPwi44YmwQEYVEV0n6Nqk5v/NUNXt/kNc7qHXHrtHhzJaQzYnAuKdNtccy5W59cx3acUPSanOmbwexbx6sU6m3c3ec0TqWHwWEiGQTr1ajnVe+n2FMqTHRZWCX6msBfdnuaFIhLItsiLwrI+wTuYCeNmsf9ZAi/fiMML6zPi3+4/6mfOFXfB8mn08Lh4Z9hsvF+Y/2MUQBJTj3DgePo3kccenoxRjJJxADKJQyJ4OsaHxbZXyLHmEXI2TwM8e849CPwi44YmwQEYVEV0n6Nqk5v/NUNXt/kNc7qHXHrtHhzJaQzYnAuKdNtccy5W59cx3acUPSanOmbwexbx6sU6m3c3ec0TqWHwWEiGQTr1ajnVe+n2FMqTHRZWCX6msBfdnuaFIhLItsiLwrI+wQ=="}}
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

(deftest a-vector-holding-a-vector
  (is (= {:v [[1]]} (fresh-read "r3"))))
