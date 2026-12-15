(ns vs.session
  "vs.session — signed values and cookies: cookie parsing /
   serialization and HMAC-SHA-256 value signing, written in-language
   over vs.crypto (no host interop, no host object).

   This is the surface of the retired JS-era vs.session that the live
   tree calls — parse-cookies, serialize-cookie, sign-value,
   unsign-value — with byte-identical answers: the HMAC is the
   RFC 2104 construction over the kernel's own SHA-256
   (vs.crypto/sha256), the signature encoding is base64url without
   padding, and cookie values are percent-encoded exactly as
   encodeURIComponent encodes (decodeURIComponent on the way back,
   with the raw value kept when the escapes are malformed). The
   JS original's JWT / CSRF / wrap-session members have no caller
   on this host and are not carried.

   SHAPES. parse-cookies returns a native map keyed by cookie name
   (string keys). serialize-cookie's opts are read by key name, so
   slab maps ({:max-age …}), ':'-keyed objects and bare-keyed
   objects all work. Session state itself is the caller's atom
   data; this namespace is pure functions over strings.

   THREAD SAFETY: no module-level mutable state." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.base.bin :as vb]
            [vs.base.crypto :as crypto]))

;; ── bytes ───────────────────────────────────────────────────────────
;; The HMAC and the signature are binaries (B1, docs/binary-native.md §7;
;; docs/binary-migration-STATUS.md): their bytes are read with
;; binary-ubyte. Text (cookie values, the percent codec) is read as a
;; string's bytes, .charCodeAt; crypto/byte-string builds a byte string.

(defn- -len [s] (if (binary? s) (count s) (.-length s)))

(defn- -byte [s i] (if (binary? s) (binary-ubyte s i) (.charCodeAt s i)))

(defn- -str-of-bytes [ints] (crypto/byte-string (vec ints)))

;; ── HMAC-SHA-256 (RFC 2104, over vs.crypto/sha256) ─────────────────

(def ^:private -block-size 64)

(defn- -xor-pad [k pad]
  (vb/of-ints (map (fn [i] (bit-xor (binary-ubyte k i) pad)) (range -block-size))))

(defn- -hmac-sha256
  "the HMAC-SHA-256 of text msg under text key, a 32-byte binary: every piece a binary and every join a byte join
   (vb/join), never `str` — a text join rewrites a split surrogate pair at a piece boundary (B1) and drops a leading
   0x01 byte (a pad starts 0x01 for a key beginning `7` or `]`): U1b inventory item 5"
  [key msg]
  (let [kb (vb/bin key)
        k0 (if (> (count kb) -block-size) (crypto/sha256 kb) kb)
        k  (vb/join [k0 (vb/of-ints (repeat (- -block-size (count k0)) 0))])]
    (crypto/sha256 (vb/join [(-xor-pad k 92) (crypto/sha256 (vb/join [(-xor-pad k 54) (vb/bin msg)]))]))))

(defn- -ct-equal?
  "Constant-time equality of two byte strings: length first, then
   every byte pair xor'd, none skipped."
  [a b]
  (and (= (-len a) (-len b))
       (zero? (reduce (fn [acc i] (bit-or acc (bit-xor (-byte a i) (-byte b i))))
                      0 (range (-len a))))))

;; ── base64url (no padding) ──────────────────────────────────────────

(def ^:private -b64-alphabet
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

(defn- -b64-char [i] (.substring -b64-alphabet i (inc i)))

(defn- -b64url-encode [bs]
  (let [n (-len bs)]
    (loop [i 0 acc []]
      (if (< i n)
        (let [b0 (-byte bs i)
              b1 (if (< (+ i 1) n) (-byte bs (+ i 1)) 0)
              b2 (if (< (+ i 2) n) (-byte bs (+ i 2)) 0)
              trip (+ (* 65536 b0) (* 256 b1) b2)
              acc (conj acc (-b64-char (bit-and (bit-shift-right trip 18) 63))
                            (-b64-char (bit-and (bit-shift-right trip 12) 63)))
              acc (if (< (+ i 1) n)
                    (conj acc (-b64-char (bit-and (bit-shift-right trip 6) 63)))
                    acc)
              acc (if (< (+ i 2) n)
                    (conj acc (-b64-char (bit-and trip 63)))
                    acc)]
          (recur (+ i 3) acc))
        (apply str acc)))))

(defn- -b64-val [c]
  (cond (and (>= c 65) (<= c 90)) (- c 65)
        (and (>= c 97) (<= c 122)) (- c 71)
        (and (>= c 48) (<= c 57)) (+ c 4)
        (= c 45) 62
        (= c 95) 63
        :else -1))

(defn- -b64url-decode
  "The binary s decodes to, or nil when s holds a character
   outside the base64url alphabet. '=' padding is tolerated."
  [s]
  (loop [i 0 acc 0 nbits 0 out []]
    (if (< i (-len s))
      (let [c (-byte s i)]
        (if (= c 61)
          (recur (inc i) acc nbits out)
          (let [v (-b64-val c)]
            (if (< v 0)
              nil
              (let [acc (+ (* acc 64) v)
                    nbits (+ nbits 6)]
                (if (>= nbits 8)
                  (let [nbits (- nbits 8)]
                    (recur (inc i)
                           (bit-and acc (dec (bit-shift-left 1 nbits)))
                           nbits
                           (conj out (bit-and (bit-shift-right acc nbits) 255))))
                  (recur (inc i) acc nbits out)))))))
      (vb/of-ints out))))

;; ── percent encoding (encodeURIComponent / decodeURIComponent) ──────

(defn- -uri-unreserved? [b]
  (or (and (>= b 65) (<= b 90))
      (and (>= b 97) (<= b 122))
      (and (>= b 48) (<= b 57))
      (= b 45) (= b 95) (= b 46) (= b 33) (= b 126)
      (= b 42) (= b 39) (= b 40) (= b 41)))

(def ^:private -hex-upper "0123456789ABCDEF")

(defn- -hex-digit [d]
  (.substring -hex-upper d (inc d)))

(defn- -uri-encode [s]
  (apply str
         (map (fn [i]
                (let [b (-byte s i)]
                  (if (-uri-unreserved? b)
                    (.substring s i (inc i))
                    (str "%" (-hex-digit (quot b 16)) (-hex-digit (rem b 16))))))
              (range (-len s)))))

(defn- -hex-val [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48)
        (and (>= c 97) (<= c 102)) (- c 87)
        (and (>= c 65) (<= c 70)) (- c 55)
        :else nil))

(defn- -uri-decode
  "The byte string s's %XX escapes decode to, or nil when an escape
   is malformed. Byte-wise: the decoded bytes are the string, as
   decodeURIComponent's UTF-8 output is."
  [s]
  (loop [i 0 out []]
    (if (< i (-len s))
      (let [b (-byte s i)]
        (if (= b 37)
          (if (< (+ i 2) (-len s))
            (let [h1 (-hex-val (-byte s (+ i 1)))
                  h2 (-hex-val (-byte s (+ i 2)))]
              (if (and h1 h2)
                (recur (+ i 3) (conj out (+ (* 16 h1) h2)))
                nil))
            nil)
          (recur (inc i) (conj out b))))
      (-str-of-bytes out))))

;; ── Cookies ─────────────────────────────────────────────────────────

(defn parse-cookies
  "Cookie header value → map of name → decoded value (string keys)."
  [header-value]
  (if (not header-value)
    {}
    (reduce (fn [out part]
              (let [p (str/trim part)
                    i (str/index-of p "=")]
                (if (or (= p "") (nil? i))
                  out
                  (let [k (str/trim (subs p 0 i))
                        v (str/trim (subs p (inc i)))]
                    (assoc out k (or (-uri-decode v) v))))))
            {}
            (str/split header-value ";"))))

(defn- -opt
  "Option named `k` (a bare name like \"max-age\") from opts given as a
   slab map (:k-keyed), a ':'-keyed object or a bare-keyed object;
   nil when absent."
  [opts k]
  (when (some? opts)
    (let [v (get opts (keyword k))]
      (if (some? v)
        v
        (let [v2 (get opts (str ":" k))]
          (if (some? v2) v2 (get opts k)))))))

(defn- -opt2 [opts k1 k2]
  (let [v (-opt opts k1)] (if (nil? v) (-opt opts k2) v)))

(defn- -same-site-str [v]
  (let [s (if (keyword? v) (name v) (str v))
        s (if (str/starts-with? s ":") (subs s 1) s)]
    (if (= s "")
      s
      (str (str/upper-case (subs s 0 1)) (subs s 1)))))

(defn serialize-cookie
  "Set-Cookie header value. opts: {:max-age :expires :path :domain :secure
   :http-only :same-site} (camelCase aliases accepted). :expires is
   emitted as given — pass an RFC 1123 date string."
  ([name value] (serialize-cookie name value nil))
  ([name value opts]
   (let [max-age   (-opt2 opts "max-age" "maxAge")
         expires   (-opt opts "expires")
         path      (-opt opts "path")
         domain    (-opt opts "domain")
         secure    (-opt opts "secure")
         http-only (-opt2 opts "http-only" "httpOnly")
         same-site (-opt2 opts "same-site" "sameSite")
         parts     [(str name "=" (-uri-encode (str value)))]
         parts     (if (some? max-age) (conj parts (str "Max-Age=" max-age)) parts)
         parts     (if (some? expires) (conj parts (str "Expires=" expires)) parts)
         parts     (conj parts (str "Path=" (or path "/")))
         parts     (if domain (conj parts (str "Domain=" domain)) parts)
         parts     (if (or secure (= http-only "secure")) (conj parts "Secure") parts)
         parts     (if http-only (conj parts "HttpOnly") parts)
         parts     (if same-site (conj parts (str "SameSite=" (-same-site-str same-site))) parts)]
     (str/join "; " parts))))

;; ── Signing ─────────────────────────────────────────────────────────

(defn sign-value
  "\"value.signature\" — the signature is a base64url HMAC-SHA-256 of value."
  [value secret]
  (let [s (str value)]
    (str s "." (-b64url-encode (-hmac-sha256 (str secret) s)))))

(defn unsign-value
  "The value if the signature checks out, else nil."
  [signed secret]
  (if (or (not signed) (not (string? signed)))
    nil
    (let [idx (str/last-index-of signed ".")]
      (if (or (nil? idx) (< idx 0))
        nil
        (let [value (subs signed 0 idx)
              sig   (-b64url-decode (subs signed (inc idx)))]
          (cond (nil? sig) nil
                (not (-ct-equal? (-hmac-sha256 (str secret) value) sig)) nil
                :else value))))))
