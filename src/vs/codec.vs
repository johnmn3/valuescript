(ns vs.codec
  "vs.codec — eve's eve.codec (a value ⇄ eve's bytes; FORMAT-V1), the one public API (John's layering, 2026-11-26;
   INSPECT-SIMULATOR-PLAN U1 L6): eve's own implementation, every public name under a vs.* name. A program names this
   namespace, never eve.codec.

   TEXT CODECS (atom.broker G4, 2026-12-08: the broker's JWTs, password hashes and OAuth URLs called these names and
   nothing defined them): base64url (RFC 4648 §5, unpadded on encode; either alphabet, padded or not, on decode),
   lower-case hex and RFC 3986 percent-encoding, over bytes as vs.base.crypto reads them (a string is its bytes; a vector
   of 0..255; a binary). The -bytes decoders answer a vector of 0..255 (eve.crypto's bytes); base64url-decode the
   decoded bytes as a string (their one string view: a JWT's JSON is read as text); the encoders text."
  (:refer-clojure :exclude [encode-sab-pointer encode-eve-pointer host-bytes? eve-bytes->value value->eve-bytes register-collection-writer! write-collection! value+sio->eve-bytes encode-value encode-val encode-val-out-of-line encode-key decode encode-fresh-pointer set-direct-map-encoder!])
  (:require [eve.codec :as e]
            [vs.base.crypto :as bc]
            [vs.base.bin :as bin]
            [clojure.string :as str]))

(def encode-sab-pointer e/encode-sab-pointer)
(def encode-eve-pointer e/encode-eve-pointer)
(def host-bytes? e/host-bytes?)
(def eve-bytes->value e/eve-bytes->value)
(def value->eve-bytes e/value->eve-bytes)
(def register-collection-writer! e/register-collection-writer!)
(def write-collection! e/write-collection!)
(def value+sio->eve-bytes e/value+sio->eve-bytes)
(def encode-value e/encode-value)
(def encode-val e/encode-val)
(def encode-val-out-of-line e/encode-val-out-of-line)
(def encode-key e/encode-key)
(def decode e/decode)
(def encode-fresh-pointer e/encode-fresh-pointer)
(def set-direct-map-encoder! e/set-direct-map-encoder!)


;; ── base64url, hex, percent-encoding ────────────────────────────────

(defn- -url-alphabet
  "standard base64 text in the URL alphabet, unpadded: + as -, / as _, every = dropped"
  [t]
  (-> t (str/replace "+" "-") (str/replace "/" "_") (str/replace "=" "")))

(defn- -std-alphabet
  "base64 text in either alphabet, padded or not, as standard padded base64: - as +, _ as /, = to a multiple of 4"
  [t]
  (let [t (-> t (str/replace "-" "+") (str/replace "_" "/"))
        r (mod (.-length t) 4)]
    (if (zero? r) t (str t (if (= r 2) "==" (if (= r 3) "=" ""))))))

(defn- -bin "bytes x (a string, a binary, a vector of 0..255, a byte array) as a binary" [x]
  (if (binary? x) x (bin/bin (bc/byte-string x))))

(defn base64url-encode "the base64url text (RFC 4648 §5, no padding) of bytes x" [x]
  (-url-alphabet (bin/to-b64 (-bin x))))

(defn base64url-encode-bytes "the base64url text (RFC 4648 §5, no padding) of bytes x — a vector of 0..255 as well"
  [x] (base64url-encode x))

(defn- -decode "the binary base64 text t names (the URL or the standard alphabet, padded or not)" [t]
  (bin/from-b64 (if (nil? t) "" (-std-alphabet t))))

(defn base64url-decode
  "the bytes base64 text names (the URL or the standard alphabet, padded or not), as a string — their one string view"
  [t]
  (vs.core/rt-bin-str (-decode t)))

(defn base64url-decode-bytes "the bytes base64 text names, a vector of 0..255" [t]
  (bin/ints (-decode t)))

(defn hex-encode "the lower-case hex of bytes x (two digits a byte)" [x] (bin/hex (-bin x)))

(def ^:private -pct-digits "0123456789ABCDEF")

(defn url-encode
  "RFC 3986 percent-encoding of x (its string) for one URL component: an unreserved byte (A-Z a-z 0-9 - . _ ~) as it
   is, every other byte as %XX in upper-case hex — encodeURIComponent's output with ! ' ( ) * encoded too"
  [x]
  (let [s (str x)
        n (.-length s)]
    (loop [i 0 acc (transient [])]
      (if (< i n)
        (let [b (.charCodeAt s i)]
          (recur (inc i)
                 (if (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122)) (and (>= b 48) (<= b 57))
                         (= b 45) (= b 46) (= b 95) (= b 126))
                   (conj! acc b)
                   (-> acc (conj! 37) (conj! (.charCodeAt -pct-digits (quot b 16)))
                       (conj! (.charCodeAt -pct-digits (rem b 16)))))))
        (vs.core/rt-bin-str (bin/of-ints (persistent! acc)))))))
