(ns inspect.blob-broker
  "inspect.blob-broker — the object store of `vs inspect`'s simulator, in VS on the native launcher: the part Tigris
   (S3) plays for atom.broker. INSPECT-SIMULATOR-PLAN U3.

   THE ROUTES are S3's path style, /<bucket>/<key>, each signed — AWS Signature V4 in the query (X-Amz-Algorithm,
   -Credential, -Date, -Expires, -SignedHeaders host, -Signature), as the broker's Worker presigns them
   (broker.blobs.proxy over vs.net.s3-sign). The signature is checked against the store's own credential: the same
   canonical request, string to sign and key chain (vs.net.s3-sign's buildCanonicalRequest, sha256Hex,
   deriveSigningKey, hmacSha256), so a URL this store accepts is one Tigris would. PUT stores the body's bytes, GET
   answers them, HEAD answers 200 when held (404 when not), DELETE forgets (204). A missing, foreign, expired or wrong
   signature is a 403 with S3's error code. Every answer carries Access-Control-Allow-Origin: * and OPTIONS is a
   preflight, so a page reaches the store direct. There is no unsigned route and no /blob/<sha> route: a client holds
   a URL, never the store's key. GET /health answers the store's counts — {role puts gets heads deletes refused objects},
   CORS open — the dashboard's map reads them (as eve's store's /health); it carries no blob.

   THE BLOBS live in this process (an atom of [bucket key] -> bytes), as long as the simulator runs.

   ENVIRONMENT. BLOB_PORT (default 9980) · TIGRIS_ACCESS_KEY_ID and TIGRIS_SECRET_ACCESS_KEY, the credential it
   accepts (the broker's, as the simulator hands the same bindings to both) · TIGRIS_REGION (default auto)."
  (:require [vs.http.net :as hn]
            [vs.base.bin :as bin]
            [vs.net.s3-sign :as s3]
            [clojure.string :as str]))

(def -blobs (atom {}))   ; [bucket key] -> the bytes (a binary)
(def -counts (atom {"puts" 0 "gets" 0 "heads" 0 "deletes" 0 "refused" 0}))   ; what /health answers

(def CORS [["Access-Control-Allow-Origin" "*"]
           ["Access-Control-Allow-Methods" "GET, PUT, HEAD, DELETE, OPTIONS"]
           ["Access-Control-Allow-Headers" "content-type"]
           ["Access-Control-Expose-Headers" "etag, content-length"]
           ["Access-Control-Max-Age" "600"]])

(defn- answer
  ([status] (answer status [] ""))
  ([status hs body] {:status status :headers (into (vec CORS) hs) :body body}))

(defn- s3-error [status code msg]
  (answer status [["Content-Type" "application/xml"]]
          (str "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Error><Code>" code "</Code><Message>" msg
               "</Message></Error>")))

;; ── the query and the path ───────────────────────────────────────────────────────────────────────────────────────
(defn- hexv [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48) (and (>= c 65) (<= c 70)) (- c 55) (and (>= c 97) (<= c 102)) (- c 87)
        :else nil))

(defn pct-decode
  "the bytes %XX escapes name, as a string (a string's bytes are its UTF-8: the binary's one string view); a + stays a +"
  [s]
  (if (nil? (str/index-of s "%"))
    s
    (let [n (.-length s)]                          ; bytes: the loop reads bytes (.charCodeAt); `count` is UTF-16 units here
      (loop [i 0 out (transient [])]
        (if (>= i n)
          (vs.core/rt-bin-str (bin/of-ints (persistent! out)))
          (let [c (.charCodeAt s i)
                h (when (and (= c 37) (< (+ i 2) n)) (hexv (.charCodeAt s (inc i))))
                l (when h (hexv (.charCodeAt s (+ i 2))))]
            (if (and h l)
              (recur (+ i 3) (conj! out (+ (* 16 h) l)))
              (recur (inc i) (conj! out c)))))))))

(defn query-params
  "the query string's parameters, decoded: {name value} (a repeated name its last value)"
  [q]
  (if (or (nil? q) (= q ""))
    {}
    (reduce (fn [m kv]
              (let [i (str/index-of kv "=")]
                (if (nil? i) (assoc m (pct-decode kv) "") (assoc m (pct-decode (subs kv 0 i)) (pct-decode (subs kv (inc i)))))))
            {} (str/split q #"&"))))

;; ── the signature ────────────────────────────────────────────────────────────────────────────────────────────────
(defn- digits [s i n]
  (loop [k i acc 0] (if (< k (+ i n)) (recur (inc k) (+ (* acc 10) (- (.charCodeAt s k) 48))) acc)))

(defn- days-from-civil [y m d]           ; Hinnant, as vs.net.s3-sign's
  (let [y (if (<= m 2) (- y 1) y)
        era (quot y 400)
        yoe (- y (* era 400))
        doy (+ (quot (+ (* 153 (if (> m 2) (- m 3) (+ m 9))) 2) 5) (- d 1))
        doe (+ (* yoe 365) (quot yoe 4) (- (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn amz-date-ms
  "epoch millis of an X-Amz-Date (20260408T120000Z), nil when it is not one"
  [s]
  (when (and (string? s) (re-matches #"[0-9]{8}T[0-9]{6}Z" s))
    (+ (* 86400000 (days-from-civil (digits s 0 4) (digits s 4 2) (digits s 6 2)))
       (* 3600000 (digits s 9 2)) (* 60000 (digits s 11 2)) (* 1000 (digits s 13 2)))))

(defn check
  "nil when the request (method, path as sent, host, query params) carries a live signature by the credential `cred`
   ({:access-key-id :secret-access-key :region}) at time `now` (ms); else [status code message]"
  [cred method path host qp now]
  (let [alg (get qp "X-Amz-Algorithm")
        credential (get qp "X-Amz-Credential")
        date (get qp "X-Amz-Date")
        expires (get qp "X-Amz-Expires")
        sig (get qp "X-Amz-Signature")
        parts (when credential (str/split credential #"/"))
        t (amz-date-ms date)
        ttl (when (and expires (re-matches #"[0-9]+" expires)) (parse-long expires))]
    (cond
      (nil? sig) [403 "AccessDenied" "no signature: every request is presigned"]
      (not= alg "AWS4-HMAC-SHA256") [400 "AuthorizationQueryParametersError" "X-Amz-Algorithm is not AWS4-HMAC-SHA256"]
      (not= (get qp "X-Amz-SignedHeaders") "host") [400 "AuthorizationQueryParametersError" "SignedHeaders is not host"]
      (or (not= 5 (count parts)) (nil? t) (nil? ttl))
      [400 "AuthorizationQueryParametersError" "a malformed credential, date or expiry"]
      (not= (first parts) (:access-key-id cred)) [403 "InvalidAccessKeyId" "the access key is not this store's"]
      (> now (+ t (* 1000 ttl))) [403 "AccessDenied" "Request has expired"]
      :else
      (let [[_ day region service _] parts
            canonical (s3/buildCanonicalRequest {:method method :path (pct-decode path) :host host :dateTime date
                                                 :expires expires :credential credential})
            sts (str "AWS4-HMAC-SHA256\n" date "\n" (str/join "/" (rest parts)) "\n" (s3/sha256Hex canonical))
            want (s3/bytesToHex (s3/hmacSha256 (s3/deriveSigningKey (:secret-access-key cred) day region service) sts))]
        (when (not= want (str/lower-case sig))
          [403 "SignatureDoesNotMatch" "The request signature we calculated does not match the signature you provided"])))))

;; ── the handler ──────────────────────────────────────────────────────────────────────────────────────────────────
(defn handler
  "the store's Ring handler (vs.http.net's request map) over credential `cred`; `now-ms` the clock"
  [cred now-ms]
  (fn [req]
    (let [method (str/upper-case (name (:request-method req)))
          path (:uri req)
          seg (rest (str/split path #"/" 3))
          bucket (first seg)
          k (second seg)]
      (cond
        (= method "OPTIONS") (answer 204)
        (and (= method "GET") (= path "/health"))
        (answer 200 [["Content-Type" "application/json"]]
                (str "{\"role\":\"blob broker\",\"objects\":" (count (deref -blobs))
                     (apply str (map (fn [[k v]] (str ",\"" k "\":" v)) (deref -counts))) "}"))
        (or (nil? bucket) (= bucket "") (nil? k) (= k "")) (s3-error 404 "NoSuchKey" "a path names /<bucket>/<key>")
        :else
        (let [bad (check cred method path (get (:headers req) "host" "") (query-params (:query-string req)) (now-ms))
              id [(pct-decode bucket) (pct-decode k)]]
          (swap! -counts update (case method "PUT" "puts" "GET" "gets" "HEAD" "heads" "DELETE" "deletes" "refused") inc)
          (if bad
            (do (swap! -counts update "refused" inc) (apply s3-error bad))
            (case method
              "PUT" (let [body (bin/bin (or (:body req) ""))]
                      (swap! -blobs assoc id body)
                      (answer 200 [["ETag" (str "\"" (s3/sha256Hex body) "\"")]] ""))
              "GET" (if-let [v (get (deref -blobs) id)]
                      (answer 200 [["Content-Type" "application/octet-stream"]] v)
                      (s3-error 404 "NoSuchKey" "The specified key does not exist."))
              "HEAD" (if-let [v (get (deref -blobs) id)]
                       (assoc (answer 200 [["Content-Length" (str (bin/len v))]] "") :head? true)
                       (assoc (answer 404) :head? true))
              "DELETE" (do (swap! -blobs dissoc id) (answer 204))
              (s3-error 405 "MethodNotAllowed" (str method " is not a store method")))))))))

(defn run!
  "serves until the host closes the bridge"
  []
  (let [env (fn [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
        cred {:access-key-id (env "TIGRIS_ACCESS_KEY_ID" nil) :secret-access-key (env "TIGRIS_SECRET_ACCESS_KEY" nil)
              :region (env "TIGRIS_REGION" "auto")}]
    (when (or (nil? (:access-key-id cred)) (nil? (:secret-access-key cred)))
      (throw (ex-info "blob-broker: TIGRIS_ACCESS_KEY_ID and TIGRIS_SECRET_ACCESS_KEY name no credential" {})))
    (hn/serve (handler cred (fn [] (System/currentTimeMillis)))
              {:port (parse-long (env "BLOB_PORT" "9980"))
               :on-listen (fn [p] (println (str "blob-broker: listening on http://127.0.0.1:" p)))})))

(run!)
