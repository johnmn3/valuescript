(ns vs.signing
  "vs.signing — manifest signatures (atom.broker's trust layer 2): Ed25519 over a manifest's canonical JSON, through
   vs.crypto. It replaces the JavaScript-era vs.signing.canonical and vs.signing.ed25519 (WebCrypto through js/ names,
   retired with atom.broker's src/vs on 2026-10-08; read them at atom.broker 19371a631) with the same byte domain, so a
   manifest those signed verifies here and the same seed signs it to the same bytes (RFC 8032 is deterministic).

   A manifest is a map with string (or keyword) keys whose values are maps, vectors, strings, integers, booleans and
   nil — JSON's domain. THE CANONICAL JSON: object keys sorted, no whitespace, strings escaped as JSON.stringify
   escapes them (\\\" \\\\ and the control characters; everything else as it is), integers in decimal; a float, a
   keyword value or anything else outside the domain is refused. THE MANIFEST NORMAL FORM (canonicalize-manifest):
   \"modules\" sorted by their \"id\", each module's \"deps\" sorted. THE SIGNED BYTES: the UTF-8 of the canonical JSON of
   the normal form with the \"signature\" key removed. THE SIGNATURE: {\"pubkey\" <32 bytes hex> \"sig\" <64 bytes hex>
   \"signedAt\" <text> \"signer\" <text, optional>}; signedAt is not signed (it was not in the JavaScript scheme either).

   Seeds, keys and signatures are eve.net's bytes (vs.net.bytes): eve.bin binaries since eve's U2 (2026-12-09), as
   vs.crypto's Ed25519 takes them; a seed handed in as the core's binary or a sequence of 0..255 is made eve's binary
   here (vs.bin/eve)."
  (:require [clojure.string :as str]
            [vs.crypto :as crypto]
            [vs.cljs.json :as json]
            [vs.net.bytes :as b]
            [vs.bin :as vbin]))

(defn- key-text [k]
  (cond (string? k) k
        (keyword? k) (name k)
        :else (throw (ex-info (str "vs.signing: an object key must be a string, not " (pr-str k)) {:stage "invalid-type"}))))

(declare canonical-json)

(defn- encode [v]
  (cond
    (nil? v) "null"
    (boolean? v) (if v "true" "false")
    (integer? v) (str v)
    (string? v) (json/quote-str v)
    (map? v) (str "{"
                  (str/join "," (map (fn [[k x]] (str (json/quote-str k) ":" (encode x)))
                                     (sort-by first (map (fn [[k x]] [(key-text k) x]) v))))
                  "}")
    (or (vector? v) (seq? v)) (str "[" (str/join "," (map encode v)) "]")
    :else (throw (ex-info (str "vs.signing: not in the canonical JSON domain: " (pr-str v)) {:stage "invalid-type"}))))

(defn canonical-json
  "the canonical JSON text of v (sorted keys, no whitespace); a value outside JSON's integer domain is refused"
  [v]
  (encode v))

(defn canonical-bytes "the UTF-8 bytes of v's canonical JSON, a binary (eve.net.bytes/utf8)" [v] (b/utf8 (canonical-json v)))

(defn- field [m k] (if (contains? m k) (get m k) (get m (keyword k))))

(defn canonicalize-manifest
  "the manifest normal form: \"modules\" sorted by \"id\", each module's \"deps\" sorted (key order is canonical-json's)"
  [m]
  (when-not (map? m) (throw (ex-info "vs.signing: a manifest must be a map" {:stage "invalid-type"})))
  (let [mk (if (contains? m "modules") "modules" :modules)
        mods (get m mk)]
    (if (sequential? mods)
      (assoc m mk (vec (sort-by (fn [x] (str (field x "id")))
                                (map (fn [x] (let [dk (if (contains? x "deps") "deps" :deps)]
                                               (if (sequential? (get x dk)) (assoc x dk (vec (sort (get x dk)))) x)))
                                     mods))))
      m)))

(defn- unsigned [m] (dissoc m "signature" :signature))

(defn signed-bytes "the bytes a manifest's signature covers" [m] (canonical-bytes (canonicalize-manifest (unsigned m))))

(defn sign-manifest
  "m (its \"signature\" key replaced) with the signature of its signed bytes under the 32-byte Ed25519 seed;
   opts {:signed-at text (required: the signature's \"signedAt\") :signer text (optional)}"
  [m seed {:keys [signed-at signer]}]
  (let [seed (vbin/eve seed)]
    (when-not (= 32 (b/bcount seed)) (throw (ex-info "vs.signing: the seed must be 32 bytes" {:stage "sign"})))
    (when-not (string? signed-at) (throw (ex-info "vs.signing: :signed-at is required" {:stage "sign"})))
    (assoc (unsigned m) "signature"
           (cond-> {"pubkey" (b/hex (crypto/ed25519-public-key seed))
                    "sig" (b/hex (crypto/ed25519-sign seed (signed-bytes m)))
                    "signedAt" signed-at}
             (some? signer) (assoc "signer" signer)))))

(defn- hex-of-size [s n]
  (when (and (string? s) (= (* 2 n) (count s)) (re-matches #"[0-9a-fA-F]*" s)) (b/unhex s)))

(defn verify-manifest
  "{:ok true :pubkey hex} when m's signature verifies over its signed bytes (and, with :expected-pubkey, is that key's),
   else {:ok false :reason text}"
  ([m] (verify-manifest m nil))
  ([m {:keys [expected-pubkey]}]
   (let [s (when (map? m) (field m "signature"))
         pk (when (map? s) (hex-of-size (field s "pubkey") 32))
         sig (when (map? s) (hex-of-size (field s "sig") 64))]
     (cond
       (not (map? m)) {:ok false :reason "manifest-not-object"}
       (not (map? s)) {:ok false :reason "not-signed"}
       (or (nil? pk) (nil? sig)) {:ok false :reason "signature-malformed"}
       (and (some? expected-pubkey) (not= (str/lower-case expected-pubkey) (str/lower-case (field s "pubkey"))))
       {:ok false :reason "pubkey-mismatch"}
       (not (crypto/ed25519-verify pk (signed-bytes m) sig)) {:ok false :reason "signature-invalid"}
       :else {:ok true :pubkey (b/hex pk)}))))
