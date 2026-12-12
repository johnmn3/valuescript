(ns vs.net.s3-sign
  "vs.net.s3-sign — AWS Signature V4 presigned URLs for direct object-store
   blob I/O (client-side presign; the broker never proxies blob bytes).

   LEG-NATIVE: the body is the wasm leg's .vs end to end, with no JS
   facade (no plain objects, Uint8Array, js/Date or kernelSha256
   dep-link; a JS-interop `js/Object.is` in this file gapped its compile
   on this leg — measured: net/s3_sign_test
   `V 26 0 12785 vs.jit-wasm/emit-gap`).
   The pieces:
     - configs are maps, keyword-keyed (`:access-key-id` …); the former
       ':'-prefixed string spelling is still read (`-opt`);
     - bytes are vectors of 0..255; a string's bytes ARE its UTF-8 (this
       leg's strings are UTF-8: MEASURED `(.charCodeAt \"é\" 0)` = 195);
     - SHA-256 is the kernel's digest over a binary
       (vs.core/rt-crypto-sha256, binary in, binary out; U1b: the pads,
       digests and signing key are binaries, vs.base.bin); HMAC-SHA256 (RFC 2104) is two digests
       over the key's pads, and the signing key's pads are cached, so a URL
       costs two digests — a compiled program never frees what it
       allocates, and a long-lived broker Worker signs URLs without end;
     - hex, RFC 3986 URI encoding and the SigV4 canonical request,
       string-to-sign and key chain are .vs;
     - a date is epoch millis — what `(js/Date. …)` answers on this leg
       (analyzer.vs vs--leg-new, macros.vs expand-js-date-leg); ISO-8601
       text is accepted too — formatted here by Hinnant's civil-from-days;
     - the endpoint is parsed by `(js/URL. …)`, the leg's .vs URL map.
   Public names: presignUrl, presignUrls, deriveSigningKey,
   buildCanonicalRequest, uriEncode, sha256Hex, hmacSha256, bytesToHex,
   hexToBytes, resetSigningKeyCache. A multi-arity defn does not run in a
   linked program on this leg (MEASURED `RUN-TRIP … g2`), so the optional
   trailing arguments are a variadic tail."
  (:require [vs.base.bin :as bytes]))   ; the binary (U1b: was vs.base.net.bytes, byte strings)

;; ── config ──────────────────────────────────────────────────────────

;; (get m :k), else the ':k' string key the facade spelling used, else dflt
(defn- -opt [m kw dflt]
  (if (nil? m)
    dflt
    (let [v (get m kw)
          v (if (nil? v) (get m (str ":" (name kw))) v)]
      (if (nil? v) dflt v))))

(defn- -upper [s]                        ;; ASCII upper case over the string's bytes
  (loop [i 0 acc ""]
    (if (< i (vs.core/byte-count s))
      (let [c (.charCodeAt s i)]
        (recur (inc i) (str acc (if (and (>= c 97) (<= c 122)) (char (- c 32)) (vs.core/byte-subs s i (inc i))))))
      acc)))

(defn- -method-name [k]                  ;; :get / "get" / ":get" -> "GET"
  (-upper (cond (keyword? k) (name k)
                (nil? k) ""
                (= (.indexOf k ":") 0) (subs k 1)
                :else (str k))))

;; ── bytes and hex ───────────────────────────────────────────────────

(def -hex "0123456789abcdef")
(def -HEX "0123456789ABCDEF")

(defn bytesToHex [bytes]                ;; one join: a str per digit pair was a string per step, never freed
  (loop [i 0 acc (transient [])]
    (if (< i (count bytes))
      (let [b (nth bytes i)]
        (recur (inc i) (conj! (conj! acc (.charAt -hex (quot b 16))) (.charAt -hex (mod b 16)))))
      (apply str (persistent! acc)))))

(defn- -hex-digit [c]                    ;; c a byte: 0-9 a-f A-F its value, else -1 (as .indexOf answered)
  (cond (and (>= c 48) (<= c 57)) (- c 48)
        (and (>= c 97) (<= c 102)) (- c 87)
        (and (>= c 65) (<= c 70)) (- c 55)
        :else -1))

(defn hexToBytes [hex]
  (loop [i 0 acc []]
    (if (< (+ i 1) (vs.core/byte-count hex))
      (recur (+ i 2) (conj acc (+ (* 16 (-hex-digit (.charCodeAt hex i))) (-hex-digit (.charCodeAt hex (+ i 1))))))
      acc)))

;; ── SHA-256 and HMAC-SHA256 (RFC 2104) on the kernel's digest ──────
;; vs.core/rt-crypto-sha256 over a binary: exact, and it allocates nothing on the slab. The pure-.vs SHA-256 this
;; replaces built vectors per byte that a compiled program never frees: the broker's Worker ran out of slab on its fifth
;; 32-key /presign (each SigV4 URL is ~11 digests; measured 2026-10-16, eve's doc/network-atoms/IMPL-PLAN.md §9 A9 (k)).

(defn- -bstr [x]                         ;; the binary of a string's bytes, a binary or a byte vector
  (bytes/bin x))

(defn sha256Hex [data] (bytes/hex (vs.core/rt-crypto-sha256 (-bstr data))))

;; An HMAC key as its two 64-byte pads: the key (hashed past 64 bytes) zero-padded and xored with 0x36 / 0x5c. The
;; signer keeps the signing key's pads cached, so a URL costs two digests over two joins.
(defn- -pads [key]
  (let [k0 (bytes/bin key)
        k  (if (> (bytes/len k0) 64) (vs.core/rt-crypto-sha256 k0) k0)
        n  (bytes/len k)
        xp (fn [x] (bytes/of-ints (mapv (fn [i] (bit-xor (if (< i n) (bytes/at k i) 0) x)) (range 64))))]
    [(xp 54) (xp 92)]))

(defn- -hmac [pads data]                 ;; the 32 digest bytes, as a binary
  (vs.core/rt-crypto-sha256
    (bytes/join [(nth pads 1) (vs.core/rt-crypto-sha256 (bytes/join [(nth pads 0) (-bstr data)]))])))

(defn hmacSha256 [key data] (bytes/ints (-hmac (-pads key) data)))

;; ── URI encoding — RFC 3986 (S3 compatible), byte by byte ───────────

(defn- -safe? [c]
  (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (and (>= c 48) (<= c 57))
      (= c 45) (= c 95) (= c 46) (= c 126)))                   ;; - _ . ~

(defn uriEncode [s & more]               ;; (uriEncode s) / (uriEncode s keep-slash?)
  ;; byte-wise (.-length / .charCodeAt: a non-ASCII character's UTF-8 bytes are each escaped); text that needs no escape
  ;; is answered as itself, and the rest is joined once — a str per character was a string per step, never freed
  (let [keep-slash (first more)
        n (.-length s)
        ok? (fn [c] (or (-safe? c) (and keep-slash (= c 47))))]
    (if (loop [i 0] (cond (>= i n) true (ok? (.charCodeAt s i)) (recur (inc i)) :else false))
      s
      (loop [i 0 acc (transient [])]
        (if (< i n)
          (let [c (.charCodeAt s i)]
            (recur (inc i)
                   (if (ok? c)
                     (conj! acc (vs.core/byte-subs s i (inc i)))
                     (conj! (conj! (conj! acc "%") (.charAt -HEX (quot c 16))) (.charAt -HEX (mod c 16))))))
          (apply str (persistent! acc)))))))

;; ── signing key derivation + the single-slot cache ──────────────────

(defn- -derive [secret dateStamp region service]     ;; the signing key, as a binary
  (let [kDate    (-hmac (-pads (str "AWS4" secret)) dateStamp)
        kRegion  (-hmac (-pads kDate) region)
        kService (-hmac (-pads kRegion) service)]
    (-hmac (-pads kService) "aws4_request")))

(defn deriveSigningKey [secret dateStamp region service]
  (bytes/ints (-derive secret dateStamp region service)))

;; [params pads] of the last derivation — a memo only (an atom, so slab-resident and thread-safe)
(def -key-cache (atom nil))

(defn- -signing-pads [secret dateStamp region]
  (let [ck (str secret ":" dateStamp ":" region)
        c  (deref -key-cache)]
    (if (and c (= (nth c 0) ck))
      (nth c 1)
      (let [p (-pads (-derive secret dateStamp region "s3"))]
        (reset! -key-cache [ck p])
        p))))

(defn resetSigningKeyCache [] (reset! -key-cache nil) nil)

;; ── dates: epoch millis ⇄ "20260408T120000Z" / "20260408" ──────────

(defn- -digits [s i n]
  (loop [k i acc 0]
    (if (< k (+ i n)) (recur (inc k) (+ (* acc 10) (- (.charCodeAt s k) 48))) acc)))

(defn- -days-from-civil [y m d]          ;; Hinnant, for the proleptic Gregorian calendar, y >= 0
  (let [y   (if (<= m 2) (- y 1) y)
        era (quot y 400)
        yoe (- y (* era 400))
        doy (+ (quot (+ (* 153 (if (> m 2) (- m 3) (+ m 9))) 2) 5) (- d 1))
        doe (+ (* yoe 365) (quot yoe 4) (- (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn- -iso-ms [s]                       ;; "YYYY-MM-DD[THH:MM:SS[.sss]Z]" -> epoch millis (UTC)
  (+ (* 86400000 (-days-from-civil (-digits s 0 4) (-digits s 5 2) (-digits s 8 2)))
     (if (>= (count s) 19)
       (+ (* 3600000 (-digits s 11 2)) (* 60000 (-digits s 14 2)) (* 1000 (-digits s 17 2))
          (if (and (>= (count s) 23) (= (.charCodeAt s 19) 46)) (-digits s 20 3) 0))
       0)))

(defn- -date-ms [d]
  (cond (number? d) d
        (string? d) (-iso-ms d)
        :else       (System/currentTimeMillis)))

(defn- -pad2 [n] (if (< n 10) (str "0" n) (str n)))

(defn- -format-date-stamp [ms]           ;; civil-from-days (Hinnant), days >= 0
  (let [z   (+ (quot ms 86400000) 719468)
        era (quot z 146097)
        doe (- z (* era 146097))
        yoe (quot (+ (- doe (quot doe 1460)) (quot doe 36524) (- (quot doe 146096))) 365)
        doy (- doe (+ (* 365 yoe) (quot yoe 4) (- (quot yoe 100))))
        mp  (quot (+ (* 5 doy) 2) 153)
        d   (+ (- doy (quot (+ (* 153 mp) 2) 5)) 1)
        m   (if (< mp 10) (+ mp 3) (- mp 9))
        y   (+ yoe (* era 400) (if (<= m 2) 1 0))]
    (str y (-pad2 m) (-pad2 d))))

(defn- -format-amz-date [ms]
  (let [r (mod ms 86400000)]
    (str (-format-date-stamp ms) "T"
         (-pad2 (quot r 3600000)) (-pad2 (quot (mod r 3600000) 60000)) (-pad2 (quot (mod r 60000) 1000))
         "Z")))

;; ── canonical request ───────────────────────────────────────────────

(defn buildCanonicalRequest [params]
  (let [dateTime (-opt params :dateTime (-opt params :date-time nil))
        cqs (str "X-Amz-Algorithm=" (uriEncode "AWS4-HMAC-SHA256")
                 "&X-Amz-Credential=" (uriEncode (str (-opt params :credential nil)))
                 "&X-Amz-Date=" (uriEncode (str dateTime))
                 "&X-Amz-Expires=" (uriEncode (str (-opt params :expires nil)))
                 "&X-Amz-SignedHeaders=" (uriEncode "host"))]
    (str (-opt params :method nil) "\n" (uriEncode (-opt params :path nil) true) "\n" cqs "\n"
         "host:" (-opt params :host nil) "\n" "\n" "host\n" "UNSIGNED-PAYLOAD")))

;; ── presign ─────────────────────────────────────────────────────────

;; what every URL of one batch shares: one date, one credential, one signing key
(defn- -batch [config method ttl date]
  (let [region          (-opt config :region "auto")
        ms              (-date-ms date)
        dateStamp       (-format-date-stamp ms)
        ep              (js/URL. (-opt config :endpoint nil))
        credentialScope (str dateStamp "/" region "/s3/aws4_request")
        credential      (str (-opt config :access-key-id nil) "/" credentialScope)]
    {:method (-method-name method) :ttl ttl :dateTime (-format-amz-date ms) :scope credentialScope
     :credential credential :credential-enc (uriEncode credential) :protocol (:protocol ep) :host (:host ep)
     :bucket (-opt config :bucket nil)
     :pads (-signing-pads (-opt config :secret-access-key nil) dateStamp region)}))

(defn- -sign [b key]
  (let [dateTime     (:dateTime b)
        host         (:host b)
        path         (str "/" (:bucket b) "/" key)
        canonical    (buildCanonicalRequest {:method (:method b) :path path :host host :dateTime dateTime
                                             :expires (str (:ttl b)) :credential (:credential b)})
        stringToSign (str "AWS4-HMAC-SHA256\n" dateTime "\n" (:scope b) "\n" (sha256Hex canonical))
        signature    (bytes/hex (-hmac (:pads b) stringToSign))]
    (str (:protocol b) "//" host (uriEncode path true)
         "?X-Amz-Algorithm=AWS4-HMAC-SHA256"
         "&X-Amz-Credential=" (:credential-enc b)
         "&X-Amz-Date=" dateTime
         "&X-Amz-Expires=" (:ttl b)
         "&X-Amz-SignedHeaders=host"
         "&X-Amz-Signature=" signature)))

(defn presignUrl [config]
  (-sign (-batch config (-opt config :method "get") (-opt config :ttl 3600) (-opt config :date nil))
         (-opt config :key nil)))

;; (presignUrls config method keys) / (presignUrls config method keys ttl) -> {key url}; one
;; date, credential and signing key for the whole batch
(defn presignUrls [config method keys & more]
  (let [ttl (let [t (first more)] (if (nil? t) 3600 t))
        b   (-batch config method ttl (-opt config :date nil))]
    (reduce (fn [acc k] (assoc acc k (-sign b k))) {} keys)))
