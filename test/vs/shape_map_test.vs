(ns shape-map-test
  "C7 / EVK-6: a vector holding a map, {:v [{:x nil}]} — one of the four shapes
   VS's block reader could not read back, whoever wrote them (eve's doc/network-atoms/ADAPTERS.md §5, measured 2026-10-17;
   the backend's broker simulator test, A4b, pins them against the real broker). One shape a file: a reader's
   fault ended its program.
   SHAPES is eve's write of it (eve.net.atom/snapshot on babashka),
   VS-SHAPES VS's (vs.net.remote-atom/reset! through a stand-in — that namespace retired; the reader is now vs.atom/at, eve.net.atom: L22/vs_shapes.vs): the same root blob and blocks byte
   for byte (pinned below; VS's store also holds the root blob and the graft), so one read covers both writers. It is
   served to a FRESH reader through a broker and object-store stand-in, so every block is faulted in by key
   (by vs.net.remote-atom's fetch, decoded by eve.net.codec), never resident; the expected answer is {:v [{:x nil}]}, as Clojure reads it back.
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
  {:atom "r1" :value "{:v [{:x nil}]}" :root-key "56ee7ff3f9dfdcd08758f4d60c81c9312658f3ed370d15684bf33718daeded4d" :root-blob "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAASNxuBYm/D0sUiJRYsU/YWLC/OqGHF4V6FHsIqW0rcpkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" :blocks {"7661ad6f78d957ac4b9dbb9a459fbfddec1c2fae02de1f98e1963e870db1e34c" "AQAASwAAIAAAAAAAAO3vEIX2/kAlVC8rWSTz9vADAAAAATp4QAAAAOrq6urq6urq7u7u7u7u7u4AAAAAAAAAAAAAAAAAAAAA", "2e0ff88ba8ce1291db535c33a9ad71c0045b5ff9a2311b4b599cf4c412ba673b" "7QEAAAB2Ya1veNlXrEudu5pFn7/d7BwvrgLeH5jhlj6HDbHjTA==", "078528caffe026e535aca6e2559fcfc169ee761425cf0305b94d640978f94afc" "EgAAAAAAAAAALg/4i6jOEpHbU1wzqa1xwARbX/miMRtLWZz0xBK6Zzs=", "48dc6e0589bf0f4b14889458b14fd858b0bf3aa18717857a147b08a96d2b7299" "EgEAAAAAAAAAAQAAAAAAAAAHhSjK/+Am5TWspuJVn8/Bae52FCXPAwW5TWQJePlK/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}}
 ])

;; vs.net.remote-atom/reset! of the shape through a stand-in (L22/vs_shapes.vs): base64 bytes — re-minted under
;; ExtCID v3 (2026-10-25 ET, C5), the same root and blocks as eve's byte for byte
(def VS-SHAPES
 [
  {:atom "v1" :value "{:v [{:x nil}]}" :root-key "56ee7ff3f9dfdcd08758f4d60c81c9312658f3ed370d15684bf33718daeded4d" :root-blob "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAASNxuBYm/D0sUiJRYsU/YWLC/OqGHF4V6FHsIqW0rcpkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" :blocks {"c771ab257b7ee084b7057905f2e14233ec41508b46bc4f4e9685ff7a4772397c" "AQAASwACAAAAAAAAAEFqyTX5CYY3pFdG4HyDR0oDAAAAATp2QAAAAEjcbgWJvw9LFIiUWLFP2FiwvzqhhxeFehR7CKltK3KZ", "2ee162786787422033a539ec421baaa019de498378ff2ffce3abcf12af6bf9b3" "7QEAAADHcasle37ghLcFeQXy4UIz7EFQi0a8T06Whf96R3I5fA==", "7661ad6f78d957ac4b9dbb9a459fbfddec1c2fae02de1f98e1963e870db1e34c" "AQAASwAAIAAAAAAAAO3vEIX2/kAlVC8rWSTz9vADAAAAATp4QAAAAOrq6urq6urq7u7u7u7u7u4AAAAAAAAAAAAAAAAAAAAA", "2e0ff88ba8ce1291db535c33a9ad71c0045b5ff9a2311b4b599cf4c412ba673b" "7QEAAAB2Ya1veNlXrEudu5pFn7/d7BwvrgLeH5jhlj6HDbHjTA==", "078528caffe026e535aca6e2559fcfc169ee761425cf0305b94d640978f94afc" "EgAAAAAAAAAALg/4i6jOEpHbU1wzqa1xwARbX/miMRtLWZz0xBK6Zzs=", "48dc6e0589bf0f4b14889458b14fd858b0bf3aa18717857a147b08a96d2b7299" "EgEAAAAAAAAAAQAAAAAAAAAHhSjK/+Am5TWspuJVn8/Bae52FCXPAwW5TWQJePlK/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", "56ee7ff3f9dfdcd08758f4d60c81c9312658f3ed370d15684bf33718daeded4d" "UE5TVgEAAAAGAAAA7tsFAjp2AAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAASNxuBYm/D0sUiJRYsU/YWLC/OqGHF4V6FHsIqW0rcpkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "d80cb22846d7c6574c32aa8c03049f47b70944c8726a3ef5274e09c995606d21" "VEZSRwMAAAAAAOpYeHGhAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABW7n/z+d/c0IdY9NYMgckxJljz7TcNFWhL8zcY2u3tTQYAAAAGAAAAAAAAAAeFKMr/4CblNaym4lWfz8Fp7nYUJc8DBblNZAl4+Ur8Lg/4i6jOEpHbU1wzqa1xwARbX/miMRtLWZz0xBK6Zzsu4WJ4Z4dCIDOlOexCG6qgGd5Jg3j/L/zjq88Sr2v5s0jcbgWJvw9LFIiUWLFP2FiwvzqhhxeFehR7CKltK3KZdmGtb3jZV6xLnbuaRZ+/3ewcL64C3h+Y4ZY+hw2x40zHcasle37ghLcFeQXy4UIz7EFQi0a8T06Whf96R3I5fAeFKMr/4CblNaym4lWfz8Fp7nYUJc8DBblNZAl4+Ur8Lg/4i6jOEpHbU1wzqa1xwARbX/miMRtLWZz0xBK6Zzsu4WJ4Z4dCIDOlOexCG6qgGd5Jg3j/L/zjq88Sr2v5s0jcbgWJvw9LFIiUWLFP2FiwvzqhhxeFehR7CKltK3KZdmGtb3jZV6xLnbuaRZ+/3ewcL64C3h+Y4ZY+hw2x40zHcasle37ghLcFeQXy4UIz7EFQi0a8T06Whf96R3I5fA=="}}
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

(deftest a-vector-holding-a-map
  (is (= {:v [{:x nil}]} (fresh-read "r1"))))
