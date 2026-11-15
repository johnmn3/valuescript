(ns sim.blob-store
  "The sim's blob store: the stand-in for an S3-compatible object store that the sim's clients PUT to and GET from by presigned URL, as a
   VS program on workerd. vs/scripts/build-cf-worker builds it; the driver's
   handle (vs/test-hosts/vs_blobstore.py) runs it in its own workerd process, so its URLs are a host of their own, as
   a real store's are. Its blobs are files: the binding BLOBS is workerd's writable disk service, and each blob is the file
   blobs/<bucket>/<key> — workerd's own file I/O. The program keeps no state but its request log; the bytes are the
   files. The wrapper (vs/hosts/cloudflare/) decides nothing: this program decides every answer.

     OPTIONS *                     204, CORS (every answer carries Access-Control-Allow-Origin: *); not logged
     GET  /_log                    the request log, one line a request: METHOD TAB path TAB query; not logged
     POST /_log/clear              the log emptied, 204; not logged
     POST /<…>/presign             {keys mode ttl} → {urls {key url} ttl}: URLs on this store's own origin,
                                   /<bucket>/<key>?X-Amz-…&X-Amz-Signature=standin-<METHOD> (mode write → PUT,
                                   delete → DELETE, head → HEAD, else GET; at most 100 keys) — for a client with no
                                   broker (eve's doc/network-atoms/WIRE.md §8)
     PUT    /<bucket>/<key>?X-Amz-…  the body written to the file (a repeat PUT rewrites it, as S3 overwrites); 200
     GET    /<bucket>/<key>?X-Amz-…  200 and the bytes (application/octet-stream), or 404 NoSuchKey
     HEAD   /<bucket>/<key>?X-Amz-…  200 or 404, no body
     DELETE /<bucket>/<key>?X-Amz-…  204, or 404 NoSuchKey
     a store request with no X-Amz-Signature   403 AccessDenied (S3's answer); nothing read or written
     anything else                 404
   Every request but OPTIONS and /_log is logged.

   The bucket is the binding STORE_BUCKET's (else 404 NoSuchBucket). A key is 1-128 bytes of [0-9A-Za-z._-], neither
   `.` nor `..` (else 400 InvalidKey): no `/`, so no directory but the bucket's, and no path out of blobs/.

   A blob's bytes stay base64 text through the program, never decoded here: a PUT's body goes to the disk as the host
   handed it (:body-b64 with :body-as :b64, or :body — UTF-8 text is its own bytes), a GET's answer is the disk's,
   read :as :b64 and sent as :body-b64.

   Not here (U1-BLOB-STORE.md §3.7): verifying the signature (no credentials locally); listing, multipart upload,
   ETag, Range, conditional requests; an index beside the files. Never a /blob/<sha> endpoint:
   the store is the object store itself, keyed /<bucket>/<key> as an S3 store is."
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.cf.worker :as cf]
            [vs.cljs.json :as json]))

(def CORS {"access-control-allow-origin" "*"})

(def PREFLIGHT
  (merge CORS {"access-control-allow-methods" "GET, PUT, HEAD, DELETE, POST"
               "access-control-allow-headers" "*"
               "access-control-max-age" "86400"}))

(def OCTET "application/octet-stream")

;; the request log: test instrumentation the drivers read through GET /_log, not state the store serves — it lives
;; and dies with the live program, as the retired Python stand-in's Store.log did with its driver
(def LOG (atom []))

(defn- answer [status headers body] {:status status :headers (merge CORS headers) :body body})

(defn- text [status line] (answer status {"content-type" "text/plain; charset=utf-8"} line))

(defn- method-name [req] (str/upper-case (name (:request-method req))))

(defn- log! [req] (swap! LOG conj (str (method-name req) "\t" (:uri req) "\t" (or (:query-string req) ""))))

(defn- signed?
  "does the query carry a parameter named X-Amz-Signature, as sent? (a substring test: splitting the query into a set
   of names cost 0.09 ms a request, MEASURED 2026-10-26)"
  [req]
  (str/includes? (str "&" (or (:query-string req) "")) "&X-Amz-Signature="))

(defn- key-ok? [k] (and (some? (re-matches #"[0-9A-Za-z._-]{1,128}" k)) (not= k ".") (not= k "..")))

;; ── presign ─────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- origin
  "this store's own origin, as the client reached it: the Host header, else the request URL's"
  [req]
  (let [h (get (:headers req) "host")]
    (if (str/blank? h) (or (re-find #"^https?://[^/]+" (str (:href req))) "") (str "http://" h))))

(defn- presign [req bucket]
  (let [b (try (json/read-str (if (str/blank? (:body req)) "{}" (:body req))) (catch Exception _ nil))]
    (if (not (map? b))
      (text 400 "bad json")
      (let [ks (vec (take 100 (or (get b "keys") [])))
            ttl (or (get b "ttl") 300)
            method (get {"write" "PUT" "delete" "DELETE" "head" "HEAD"} (get b "mode") "GET")
            o (origin req)
            urls (into {} (map (fn [k] [k (str o "/" bucket "/" k "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Expires=" ttl
                                                "&X-Amz-SignedHeaders=host&X-Amz-Signature=standin-" method)])
                               ks))]
        (answer 200 {"content-type" "application/json"} (json/write-str {"urls" urls "ttl" ttl}))))))

;; ── the store: one binding fetch to the disk service a request ─────────────────────────────────────────────────
(defn- disk
  "one request to the file blobs/<bucket>/<k> through the disk service's binding"
  [method bucket k init]
  (host/binding-fetch "BLOBS" (str "https://blobs/" bucket "/" k) (assoc init :method method)))

(defn- store [req bucket k]
  (case (:request-method req)
    :put (let [b64 (:body-b64 req)
               r (if (some? b64)
                   (disk "PUT" bucket k {:body b64 :body-as :b64})
                   (disk "PUT" bucket k {:body (or (:body req) "")}))]
           (if (< (:status r) 300) (answer 200 {"content-type" OCTET} "") (text (:status r) "write failed")))
    :get (let [r (disk "GET" bucket k {:as :b64})]
           (cond (= 200 (:status r)) {:status 200 :headers (merge CORS {"content-type" OCTET}) :body-b64 (:body r)}
                 (= 404 (:status r)) (text 404 "NoSuchKey")
                 :else (text (:status r) "read failed")))
    :head (answer (:status (disk "HEAD" bucket k {})) {} nil)
    :delete (let [r (disk "DELETE" bucket k {})]
              (cond (< (:status r) 300) (answer 204 {} nil)
                    (= 404 (:status r)) (text 404 "NoSuchKey")
                    :else (text (:status r) "delete failed")))))

(defn- store-request
  "a PUT / GET / HEAD / DELETE of /<bucket>/<key>: the path, the key and the signature checked, then the disk"
  [req]
  (let [m (re-matches #"/([^/]+)/(.*)" (:uri req))
        bucket (System/getenv "STORE_BUCKET")]
    (cond (nil? m) (text 404 "not found")
          (not= (nth m 1) bucket) (text 404 "NoSuchBucket")
          (not (key-ok? (nth m 2))) (text 400 "InvalidKey")
          (not (signed? req)) (text 403 "AccessDenied")
          :else (store req bucket (nth m 2)))))

;; ── the handler ─────────────────────────────────────────────────────────────────────────────────────────────────
(defn handler [req]
  (let [method (:request-method req) uri (:uri req)]
    (cond
      (= :options method) {:status 204 :headers PREFLIGHT :body nil}
      (and (= :get method) (= "/_log" uri)) (text 200 (apply str (map (fn [l] (str l "\n")) @LOG)))
      (and (= :post method) (= "/_log/clear" uri)) (do (reset! LOG []) (answer 204 {} nil))
      :else
      (do (log! req)
          (cond (and (= :post method) (str/ends-with? uri "/presign")) (presign req (System/getenv "STORE_BUCKET"))
                (contains? #{:put :get :head :delete} method) (store-request req)
                :else (text 404 "not found"))))))

(cf/serve handler)
