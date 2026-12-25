(ns vs.base.net.blobs
  "vs.base.net.blobs (was vs.net.blob-io; the base — a program names vs.net.blobs, the facade over eve.net.blobs that keeps these names: John's layering, INSPECT-SIMULATOR-PLAN U1 L8) — vs.net.blob-io — blob I/O by SHA against an S3-compatible object store through presigned URLs: fetch blobs into the slab,
   upload a swap!'s new blobs, fetch a network atom's blocks for its reader (fetch-images, not adopted: eve.net.codec
   decodes them), the kernel's SHA table as the index, and the
   ExtCID slot's encode/decode (L14 C1/C2/C8). Blobs go DIRECT to the object store; the coordinator relays small JSON only
   (vs.net.coordinator) and there is no /blob/<sha> endpoint.

   NATIVE. Like vs.net.coordinator this is `.vs` end to end and loads on the shipped CLI: no plain object, typed array,
   WeakMap or Promise. The wire is a `vs.host` `fetch` op — a GET answered :as :bytes, a PUT whose :body is the blob's
   binary: the bytes cross the bridge as bytes, raw, no base64 on the way (vs.host THE WIRE, U1 2026-12-09) — so every
   function is synchronous — it returns its value, not a Promise. A config carries :presign — (fn [mode shas] {sha
   url}), vs.net.coordinator/presigner over the broker's /presign (B-creds, WIRE.md §8): the client holds no key id and
   no secret and signs nothing; and it may carry :fetch, a function [url init] answering {:status :headers :body},
   standing in for the host (a test's object-store stand-in).

   THE ADDRESS IS THE CHECK. A blob is addressed by the SHA-256 of its plaintext. `fetch-blob` hashes what it received
   (after decrypting, when a ctx is given) and throws `blob hash mismatch` unless it equals the address: the broker and
   the store are untrusted for content, the address is the commitment.

   ENCRYPTION. A ctx {:gak :nonce :page-id :slot-idx} (vs.net.blob-crypto) encrypts on upload and decrypts on fetch under
   the per-block HKDF key.

   THE SLAB. A fetched blob is ADOPTED by the kernel under its key (vs.core/rt-block-adopt!, eve.vs eve_block_adopt:
   the bytes verified against the key, the block rebuilt — a collection's header and inner slots, a value's canonical
   bytes — and registered in the kernel's SHA table), so a slot that names that key by content resolves to it; the
   index is that table (vs.core/rt-block-lookup). One form: there are no injected slab doors, no per-slab index here
   and no slot patcher (P8, IMPL-PLAN.md §4.4). A blob is the WIRE form of a block (WIRE.md §7, vs.net.walk).

   BYTES. A blob is a binary (vs.base.bin, U1b): read in place, handed to the kernel's rows as it is (rt-block-adopt!,
   rt-crypto-sha256, rt-block-text-bin). A byte string or a vector of 0..255 a caller hands in is taken at the edge.

   THE ExtCID SLOT. `encode-extcid` / `decode-extcid` are the pure forms of the kernel's 64-byte slot, the ExtCID core
   (PAGE_CID@0..15, INNER_OFFSET@16..21, VERSION@22, FLAGS@24, SHA-256@32..63; FORMAT.md §2.1)." {:vs/lang true}
  (:require [vs.host :as host]
            [vs.net.s3-sign :as s3]
            [vs.base.net.crypto :as crypto]
            [vs.base.net.wire :as coord]   ; (its base64 is no longer this namespace's wire: bytes cross as bytes)
            [vs.base.bin :as bytes]   ; the binary (U1b: was vs.base.net.bytes, byte strings)
            [eve.bin :as eb]
            [eve.net.codec :as codec]))

;; ── option reading ──────────────────────────────────────────────────

(defn- -opt
  ([o k] (-opt o k nil))
  ([o k dflt]
   (if (nil? o)
     dflt
     (let [v (get o k)
           v (if (nil? v) (get o (str ":" (name k))) v)
           v (if (nil? v) (get o (name k)) v)]
       (if (nil? v) dflt v)))))

(defn- -bin
  "the bytes of x as a binary, read in place below: a binary as it is, eve's binary (eve.bin's Bin) the B1 it views (its
   chunk when it views all of it, else the kernel's cut of its bytes), a byte string's bytes (one copy), a vector of
   0..255, nil as empty (vs.base.bin/bin)"
  [x]
  (if (eb/bin? x)
    (let [c (.-c x) off (.-off x) n (eb/length x)]
      (if (binary? c)
        (if (and (zero? off) (= n (count c))) c (vs.core/rt-bin-sub c off (+ off n)))
        (binary (eb/->bytes x))))
    (bytes/bin x)))

(defn- -ints [x] (bytes/ints (-bin x)))

;; ── SHA-256 ─────────────────────────────────────────────────────────

(defn sha256-hex
  "the 64-character hex SHA-256 of a binary, a byte string, a vector of 0..255 or a string's bytes — the kernel's digest
   (vs.core/rt-crypto-sha256: exact over a binary, read in place, and no slab, IMPL-PLAN.md §9 A2). The pure-.vs SHA of
   vs.net.s3-sign built a vector per byte that a compiled program never frees: a reader faulting a 300-entry map in ran
   the slab out checking 21 blobs (measured on the landing, fetch_on_miss_test.py run 2)"
  [data]
  (bytes/hex (vs.core/rt-crypto-sha256 (-bin data))))

(defn sha256Hex [data] (sha256-hex data))

;; ── the slab: the kernel's SHA table and adopt row ───────────────────────────────────────────────────────────

(defn sha-index-lookup
  "the slab offset of the block adopted under `sha` (the kernel's SHA table), nil for a miss; `slab` is ignored (one slab
   per program)"
  [slab sha]
  (vs.core/rt-block-lookup sha))

(defn shaIndexLookup [slab sha] (sha-index-lookup slab sha))

(defn blob-url [s3-config sha]
  (str (-opt s3-config :endpoint) "/" (-opt s3-config :bucket) "/" sha))

(defn blobUrl [s3-config sha] (blob-url s3-config sha))

(def -adopt-errors {-1 "allocation failed" -2 "the bytes do not hash to the key" -3 "no size class holds it"
                    -4 "the SHA table is full" -5 "bad arguments" -6 "not a block image the kernel rebuilds"
                    ;; MD-2: a block not in canonical form, refused before it is installed (hamt.vs THE
                    ;; CANONICAL-FORM VERIFIER's reason code, negated)
                    -7 "not canonical: a slot whose digest is not its child's image"
                    -8 "not canonical: a nil child under a set bit, or a hole in a vector node"
                    -9 "not canonical: a lone survivor KR gives back to its parent"
                    -10 "not canonical: a bucket out of key-byte order"
                    -11 "not canonical: a node whose one content is a bucket"
                    -12 "not canonical: a key hash that is not its key's"
                    -13 "not canonical: an entry where its hash does not lead"
                    -14 "not canonical: a count that is not its entries"
                    -15 "not canonical: a field the producers write otherwise"
                    -17 "not canonical: an RRB relaxed vector node"})

(defn load-blob-into-slab
  "adopts `bytes` (a binary, a block's wire form; a byte string or a vector is taken too) under `sha`: the block's
   offset. The kernel verifies the bytes against the key and rebuilds the block; throws naming the code when it cannot"
  [slab sha bytes]
  (let [off (vs.core/rt-block-adopt! (-bin bytes) sha)]
    (when (< off 0)
      (throw (ex-info (str "block " (subs sha 0 (min 16 (count sha))) "… not adopted (" (get -adopt-errors off "?") ")")
                      {:sha sha :code off})))
    off))

(defn read-block-bytes
  "the `size` raw bytes at slab offset `offset` (a binary): an adopted VALUE block's bytes are its canonical form"
  [slab offset size]
  (vs.core/rt-block-text-bin offset size))

(defn loadBlobIntoSlab [slab sha bytes] (load-blob-into-slab slab sha bytes))
(defn readBlockBytes [slab offset size] (read-block-bytes slab offset size))

;; ── the URL supplier + the wire (B-creds, WIRE.md §8) ───────────────
;; a config carries :presign — (fn [mode shas] {sha url}), vs.net.coordinator/presigner over the broker's /presign;
;; no key id, no secret, no local signing on the client

(defn- -urls [s3-config mode shas]
  (let [p (-opt s3-config :presign nil)]
    (if (nil? p)
      (throw (ex-info "blob store config has no :presign (vs.base.net.wire/presigner)" {:mode mode}))
      (p mode shas))))

(defn- -url [s3-config mode sha]
  (let [u (get (-urls s3-config mode [sha]) sha)]
    (if (nil? u)
      (throw (ex-info (str "no presigned URL for " (subs sha 0 (min 16 (count sha))) "…") {:sha sha :mode mode}))
      u)))

(defn- -has-gak? [ctx] (and (map? ctx) (not (nil? (or (get ctx :gak) (get ctx "gak") (get ctx ":gak"))))))

(defn- -http [s3-config url init]
  (let [f (-opt s3-config :fetch nil)
        resp (if f (f url init) (host/fetch url init))]
    (if (contains? resp :error)
      (throw (ex-info (str "blob store request failed: " (:error resp)) {:url url :error (:error resp)}))
      resp)))

(defn- -http-all
  "the responses of `reqs` ([url init] each), in their order: in flight together (vs.host/fetch-all), or one by one
   through the config's :fetch when it carries one; a request no response came for throws"
  [s3-config reqs]
  (let [f (-opt s3-config :fetch nil)
        rs (if f (mapv (fn [[u i]] (f u i)) reqs) (host/fetch-all reqs))]
    (doseq [[r [u _]] (map vector rs reqs)]
      (when (contains? r :error)
        (throw (ex-info (str "blob store request failed: " (:error r)) {:url u :error (:error r)}))))
    rs))

(defn- -url-in [urls sha mode]
  (let [u (get urls sha)]
    (if (nil? u)
      (throw (ex-info (str "no presigned URL for " (subs sha 0 (min 16 (count sha))) "…") {:sha sha :mode mode}))
      u)))

;; ── fetch a blob by SHA ─────────────────────────────────────────────

;; XOR 0xEE flips each nibble with 0xE, so a hex text's XOR-0xEE is a digit-for-digit map, one pass (U1b: this was hex →
;; bytes → a vector of ints → bytes → hex); either case in, lower-case out, the hex TEXT (the digits' binary as a string)
(def ^:private -XE-DIGIT
  (let [h "0123456789abcdef" H "0123456789ABCDEF"]
    (into {} (mapcat (fn [i] [[(.charCodeAt h i) (.charCodeAt h (bit-xor i 14))] [(.charCodeAt H i) (.charCodeAt h (bit-xor i 14))]])
                     (range 16)))))
(defn- -xor-ee-hex [hex-sha]
  (vs.core/rt-bin-str (bytes/of-ints (mapv (fn [i] (get -XE-DIGIT (.charCodeAt hex-sha i))) (range (.-length hex-sha))))))

(defn address-ok?
  "THE ADDRESS IS THE CHECK (WIRE.md §7): a blob's bytes hash to its key — or, for a SET root (a map-root image, tag
   0xED), to its key XOR 0xEE…, the band its parent carries"
  [sha got plain]
  (or (= got sha)
      (let [p (-bin plain)] (and (pos? (bytes/len p)) (= 0xED (bytes/at p 0)) (= sha (-xor-ee-hex got))))))

(defn- -body-bytes
  "the bytes of a GET's answer asked :as :bytes: its :body, a binary (the bridge's raw tail). Any other body — base64 or
   UTF-8 text — is a host that did not answer bytes, refused by name"
  [sha resp]
  (let [b (:body resp)]
    (if (binary? b)
      b
      (throw (ex-info (str "blob " (subs sha 0 (min 16 (count sha))) "…: the host answered no bytes for :as :bytes (a "
                           (if (string? b) "text" (pr-str (type b))) " body)")
                      {:sha sha :type :not-bytes})))))

(defn- -plain-of
  "the plaintext bytes of `sha`'s blob from the store's response to its GET (:as :bytes): decrypted under `ctx`, checked
   against the address"
  [sha ctx resp]
  (let [status (:status resp)]
    (if (not (and (>= status 200) (< status 300)))
      (throw (ex-info (str "Blob fetch failed: " (subs sha 0 (min 16 (count sha))) "... -> " status) {:status status :sha sha}))
      (let [wire (-body-bytes sha resp)
            plain (-bin (if (-has-gak? ctx) (crypto/crypt-blob ctx wire) wire))
            got (sha256-hex plain)]
        (if (address-ok? sha got plain)
          plain
          (throw (ex-info (str "blob hash mismatch: asked for " sha ", received " got) {:sha sha :got got})))))))

(defn- -fetch-plain!
  "fetches `sha` through `url` (a presigned GET), decrypts under `ctx`, checks the address: the plaintext bytes"
  [sha s3-config ctx url]
  (-plain-of sha ctx (-http s3-config url {:method "GET" :as :bytes})))

(defn- -fetch-blob!
  "fetches `sha` through `url` (a presigned GET), decrypts under `ctx`, checks the address, loads it: the offset"
  [slab sha s3-config ctx url]
  (load-blob-into-slab slab sha (-fetch-plain! sha s3-config ctx url)))

(defn fetch-blob
  "the slab offset of the blob `sha`: the index's when it holds it, else fetched from the store through a presigned GET
   (the config's :presign), decrypted when `ctx` carries a gak, checked against its address (`blob hash mismatch`) and
   loaded into the slab"
  ([slab sha s3-config] (fetch-blob slab sha s3-config nil))
  ([slab sha s3-config ctx]
   (let [existing (sha-index-lookup slab sha)]
     (if (not (nil? existing))
       existing
       (-fetch-blob! slab sha s3-config ctx (-url s3-config "read" sha))))))

(defn fetch-raw
  "the bytes of the blob under `sha` (a binary), fetched through a presigned GET and checked against their address —
   NOT adopted: a blob that is no block (a graft, eve.net.graft) is read this way"
  [sha s3-config]
  (let [resp (-http s3-config (-url s3-config "read" sha) {:method "GET" :as :bytes})
        status (:status resp)]
    (if (not (and (>= status 200) (< status 300)))
      (throw (ex-info (str "Blob fetch failed: " (subs sha 0 (min 16 (count sha))) "... -> " status) {:status status :sha sha}))
      (let [plain (-body-bytes sha resp)
            got (sha256-hex plain)]
        (if (= got sha)
          plain
          (throw (ex-info (str "blob hash mismatch: asked for " sha ", received " got) {:sha sha :got got})))))))

(defn fetch-images
  "{sha image} of every sha — the blob's plaintext as eve's binary (eve.bin's view over the B1, no copy: eve.net.codec
   takes binaries since eve's U2) — fetched through ONE presign call and a GET
   each, the GETs in flight together (-http-all), decrypted under `ctx` when it carries a gak, each checked against its
   address (`blob hash mismatch`; a SET root's: XOR 0xEE…). NOT adopted: the network atom's reader decodes them
   (eve.net.codec, vs.net.remote-atom)"
  ([shas s3-config] (fetch-images shas s3-config nil))
  ([shas s3-config ctx]
   (if (empty? shas)
     {}
     (let [shas (vec (distinct shas))
           urls (-urls s3-config "read" shas)
           rs (-http-all s3-config (mapv (fn [sha] [(-url-in urls sha "read") {:method "GET" :as :bytes}]) shas))]
       (into {} (map (fn [sha r] [sha (let [p (-plain-of sha ctx r)] (eb/view-bytes p 0 (count p)))]) shas rs))))))

(defn fetch-tree
  "`have` ({key image}) with every block reachable from `roots` (keys) fetched: fetch-images a level — one presign call
   and a GET a block — the keys an image names read by eve.net.codec/child-keys; a block `have` holds is not fetched"
  ([roots s3-config] (fetch-tree roots s3-config {}))
  ([roots s3-config have]
   (loop [frontier roots cache have]
     (let [want (vec (distinct (remove (fn [k] (contains? cache k)) frontier)))]
       (if (empty? want)
         cache
         (let [got (fetch-images want s3-config)]
           (recur (mapcat (fn [[_ img]] (codec/child-keys img)) got) (merge cache got))))))))

(defn fetchBlob
  ([slab sha s3-config] (fetch-blob slab sha s3-config nil))
  ([slab sha s3-config ctx] (fetch-blob slab sha s3-config ctx)))

;; the synchronous fetch is the only fetch: the same function
(defn fetchBlobSync
  ([slab sha s3-config] (fetch-blob slab sha s3-config nil))
  ([slab sha s3-config ctx] (fetch-blob slab sha s3-config ctx)))

;; ── upload ──────────────────────────────────────────────────────────

(defn upload-blob
  "PUTs the blob to the store through a presigned URL (encrypted under `ctx` when it carries a gak) — unless the store
   already holds it: a HEAD through a presigned HEAD URL answering 200 skips the PUT (the dedup of P2). Throws on a
   non-2xx"
  ([slab s3-config sha data] (upload-blob slab s3-config sha data nil))
  ([slab s3-config sha data ctx]
   (let [head (-http s3-config (-url s3-config "head" sha) {:method "HEAD"})]
     (if (= 200 (:status head))
       nil
       (let [base (-bin data)
             payload (if (-has-gak? ctx) (crypto/crypt-blob ctx base) base)
             url (-url s3-config "write" sha)
             resp (-http s3-config url {:method "PUT" :body payload
                                        :headers {"Content-Type" "application/octet-stream"}})
             status (:status resp)]
         (if (and (>= status 200) (< status 300))
           nil
           (throw (ex-info (str "Blob upload failed: " (subs sha 0 (min 16 (count sha))) "... -> " status) {:status status :sha sha}))))))))

(defn uploadBlob
  ([slab s3-config sha data] (upload-blob slab s3-config sha data nil))
  ([slab s3-config sha data ctx] (upload-blob slab s3-config sha data ctx)))

(defn upload-all
  "PUTs every [sha bytes] of `entries` (bytes a binary, a byte string or a vector of 0..255) the store does not already hold, as
   upload-blob does one — unencrypted — but a batch at a time: ONE presign call and a HEAD each, then ONE presign call
   and a PUT each for the ones the HEADs did not find (the dedup of P2), every HEAD and every PUT in flight together
   (-http-all; MEASURED 2026-10-26: the mirror's 160-message write, four round trips a block one after another, took
   592 s). Throws on a non-2xx PUT. The number of blobs PUT."
  [s3-config entries]
  (let [entries (vec (vals (reduce (fn [m [k d]] (assoc m k [k d])) {} entries)))
        shas (mapv first entries)]
    (if (empty? shas)
      0
      (let [hu (-urls s3-config "head" shas)
            heads (-http-all s3-config (mapv (fn [k] [(-url-in hu k "head") {:method "HEAD"}]) shas))
            missing (vec (keep (fn [[e h]] (when-not (= 200 (:status h)) e)) (map vector entries heads)))]
        (when (seq missing)
          (let [wu (-urls s3-config "write" (mapv first missing))
                puts (-http-all s3-config
                                (mapv (fn [[k d]]
                                        [(-url-in wu k "write")
                                         {:method "PUT" :headers {"Content-Type" "application/octet-stream"}
                                          :body (-bin d)}])
                                      missing))]
            (doseq [[[k _] r] (map vector missing puts)]
              (when-not (and (>= (:status r) 200) (< (:status r) 300))
                (throw (ex-info (str "Blob upload failed: " (subs k 0 (min 16 (count k))) "... -> " (:status r))
                                {:status (:status r) :sha k}))))))
        (count missing)))))

(defn upload-blobs
  "uploads every entry of `changed` — a map sha -> {:data bytes} | {:offset o :size n} | bytes: the entry count"
  [slab s3-config changed]
  (let [entries (seq changed)]
    (doseq [[sha info] entries]
      (let [data (cond (and (map? info) (contains? info :data)) (:data info)
                       (and (map? info) (contains? info :offset)) (read-block-bytes slab (:offset info) (:size info))
                       :else info)]
        (upload-blob slab s3-config sha data)))
    (count entries)))

(defn uploadBlobs [slab s3-config changed] (upload-blobs slab s3-config changed))

;; ── batch fetch (skeleton hydration): sha -> offset ─────────────────

(defn fetch-blob-batch
  "{sha offset} of every sha, each fetched once: the index's offsets, then ONE presign call for the rest and a GET each"
  [slab shas s3-config]
  (let [known (reduce (fn [acc sha] (let [o (sha-index-lookup slab sha)] (if (nil? o) acc (assoc acc sha o)))) {} shas)
        missing (vec (distinct (remove (fn [sha] (contains? known sha)) shas)))]
    (if (empty? missing)
      known
      (let [urls (-urls s3-config "read" missing)]
        (reduce (fn [acc sha]
                  (let [u (get urls sha)]
                    (if (nil? u)
                      (throw (ex-info (str "no presigned URL for " (subs sha 0 (min 16 (count sha))) "…") {:sha sha}))
                      (assoc acc sha (-fetch-blob! slab sha s3-config nil u)))))
                known missing)))))

(defn fetchBlobBatch [slab shas s3-config] (fetch-blob-batch slab shas s3-config))

;; ── the ExtCID slot ─────────────────────────────────────────────────
;; A slot is the 64-byte ExtCID core: PAGE_CID 0..15, INNER_OFFSET 16..21 (its
;; low four bytes here), VERSION one byte at 22, FLAGS u32 at 24, the SHA-256 at 32..63, every other byte zero. Each
;; width and offset is the program runtime's (vs.core/rt-extcid-*), the kernel's one definition (invariant A).

(def EXTCID-SIZE (vs.core/rt-extcid-core))
(def -INNER-OFF (vs.core/rt-extcid-inner-off))     ;; the page CID is the core's bytes before it
(def -VERSION-OFF (vs.core/rt-extcid-version-off))
(def -FLAGS-OFF (vs.core/rt-extcid-flags-off))
(def -SHA-OFF (vs.core/rt-extcid-sha-off))
(def -SHA-SIZE (vs.core/rt-extcid-sha-size))

(defn- -u32le [v] [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)
                   (bit-and (unsigned-bit-shift-right v 16) 255) (bit-and (unsigned-bit-shift-right v 24) 255)])

(defn encode-extcid
  "the 64-byte slot (a vector of 0..255) of {:page-cid <16 bytes> :inner-offset n :flags n :sha <32 bytes | 64 hex>};
   absent fields are zero (VERSION is 3, the kernel's; flags default to ACTIVE: an active slot)"
  [{:keys [page-cid inner-offset flags sha]}]
  (let [slot (vec (repeat EXTCID-SIZE 0))
        put (fn [s off bs] (reduce (fn [acc i] (assoc acc (+ off i) (nth bs i))) s (range (count bs))))
        shab (cond (nil? sha) nil
                   (string? sha) (if (= (.-length sha) 64) (s3/hexToBytes sha) (-ints sha))
                   :else (vec sha))]
    (-> slot
        (put 0 (if page-cid (-ints page-cid) []))
        (put -INNER-OFF (-u32le (or inner-offset 0)))
        (put -VERSION-OFF [(vs.core/rt-extcid-version)])
        (put -FLAGS-OFF (-u32le (if (nil? flags) (vs.core/rt-extcid-f-active) flags)))
        (put -SHA-OFF (if shab shab [])))))

(defn decode-extcid
  "{:page-cid [16] :inner-offset n :version n :flags n :sha <64 hex>} of a 64-byte slot (a byte string, a binary or a
   vector), read in place"
  [slot]
  (let [s (-bin slot)]
    {:page-cid (mapv (fn [i] (bytes/at s i)) (range -INNER-OFF))
     :inner-offset (bytes/read-u32le s -INNER-OFF)
     :version (bytes/at s -VERSION-OFF)
     :flags (bytes/read-u32le s -FLAGS-OFF)
     :sha (bytes/hex-at s -SHA-OFF -SHA-SIZE)}))
