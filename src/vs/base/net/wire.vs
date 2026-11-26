(ns vs.base.net.wire
  "vs.base.net.wire (was vs.net.coordinator; the base — a program names vs.net.wire, the facade over eve.net.wire that keeps these names: John's layering, INSPECT-SIMULATOR-PLAN U1 L8) — vs.net.coordinator — client of the network atom's broker wire protocol (L14 C1/C2; eve's doc/network-atoms/WIRE.md).
   Talks to the broker for atom lifecycle, root pointer CAS, reader leases and credential refresh. Small JSON only by design:
   blobs ride presigned object-store URLs (vs.net.blob-io), never this wire.

   NATIVE. Computation is `.vs` end to end (rule 16, arm a): base64, hex, the skeleton codec, the request and response
   composition and the credential cache are values and functions; there is no plain object, typed array, Promise or
   host constructor, so the namespace loads and runs on the shipped CLI. The one host capability is the wire: an HTTP
   request is a `vs.host` `fetch` op (the host makes the platform call; a program under no host fails loudly with
   `no host serves op family :fetch`). Every client function is synchronous — it returns its value, not a Promise — as
   `vs.cf.kv` and `vs.host` do.

   SHAPES. A config is a map {:endpoint :domain-id :atom-id :api-key}; a key is read as the keyword, else as the
   `\":k\"` string the earlier plain-object spelling used. A config may carry :fetch — a function [url init] answering
   {:status n :headers {…} :body text} — which stands in for the host's `fetch` (a test's stand-in broker, a caller with
   its own transport). Bytes are byte strings (a string whose characters are bytes, vs/docs/abi.md §Bytes) or vectors of
   0..255; a function that answers bytes answers a byte string. Results are keyword maps ({:status \"ok\" :epoch n}).

   NAMES. kebab-case is the namespace's own spelling (build-skeleton, parse-skeleton, base64-encode, base64-decode,
   create-atom, deref-atom, cas-root, release-reader, renew-lease, presign); the camelCase names of the earlier facade
   (buildSkeleton, parseSkeleton, blobToBase64, base64ToBlob, createAtom, derefAtom, casRoot, releaseReader,
   releaseReader) answer the same functions. The object-store secret never reaches a client: blob URLs come presigned
   from the broker's /presign (B-creds, WIRE.md §8).

   NOT HERE. The wire's 30 s per-request bound was the platform's AbortSignal; a `fetch` op carries no timeout, so a host
   that wants one applies it. Nothing in this namespace holds module-level mutable state but the credential cache (an
   atom: slab-resident, safe on any thread)." {:vs/lang true}
  (:require [vs.host :as host]
            [vs.cljs.json :as json]
            [vs.base.net.bytes :as bytes]))

;; ── option reading ──────────────────────────────────────────────────

(defn- -opt
  "(get o k) else the ':k' string key; dflt when neither is there (o nil is an empty config)"
  ([o k] (-opt o k nil))
  ([o k dflt]
   (if (nil? o)
     dflt
     (let [v (get o k)
           v (if (nil? v) (get o (str ":" (name k))) v)
           v (if (nil? v) (get o (name k)) v)]
       (if (nil? v) dflt v)))))

;; a response-body field: the wire's snake_case key first, then the kebab spelling
(defn- -bget [body snake kebab]
  (if (map? body)
    (let [v (get body snake)]
      (if (nil? v) (get body kebab) v))
    nil))

(defn- -or0 [v] (if (nil? v) 0 v))

;; ── bytes ───────────────────────────────────────────────────────────

(defn- -bstr
  "the bytes of x as a byte string, read in place by the codecs below: a byte string as it is, a binary's bytes (one
   copy), a vector of 0..255 joined once, nil as empty (U1b: this was every blob turned into a vector of ints)"
  [x]
  (cond (nil? x) ""
        (binary? x) (vs.core/rt-bin-str x)
        (bytes/byte-string? x) x
        :else (bytes/of-ints x)))

;; ── base64 (vs.net.bytes: a byte string in, text out, and back) ──────

(defn base64-encode
  "the base64 text of bytes (a byte string or a vector of 0..255)"
  [b]
  (bytes/to-b64 (-bstr b)))

(defn base64-decode
  "the byte string base64 text names (characters outside the alphabet are skipped; nil is empty)"
  [b64]
  (bytes/from-b64 b64))

(defn blobToBase64 [bytes] (base64-encode bytes))
(defn base64ToBlob [b64] (base64-decode b64))

(defn- -decode-blob-field [v]
  (if (string? v) (base64-decode v) v))

;; ── skeleton blob codec ─────────────────────────────────────────────
;; the bytes "SKEL" · u32 LITTLE-ENDIAN version · u32 LE prior-count · u32 LE branch-count · prior SHAs (32 B each) ·
;; branch SHAs (32 B each). The SHAs are 64-character hex in the API, 32 raw bytes in the blob. The counts are
;; little-endian because that is how production reads them (b80bb555f:old/src/eve/coordinator.cljs:242-268,
;; `getUint32 dv 8 true`); this codec wrote them big-endian before 2026-10-16 (eve's doc/network-atoms/WIRE.md §4).

(def -SKEL-MAGIC-BYTES [0x53 0x4B 0x45 0x4C])

(defn- -u32le [v]
  [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)
   (bit-and (unsigned-bit-shift-right v 16) 255) (bit-and (unsigned-bit-shift-right v 24) 255)])

(defn parse-skeleton
  "the skeleton blob's {:version n :prior-shas [hex …] :branch-shas [hex …]}, nil for a blob that is shorter than its
   header, does not open with the SKEL magic, or is shorter than the SHAs its counts promise. The blob (a byte string, a
   binary or a vector of 0..255) is read in place: its counts by read-u32le, each SHA's hex by hex-at"
  [bytes]
  (let [s (-bstr bytes)
        n (bytes/len s)]
    (if (or (< n 16)
            (not (and (= 0x53 (bytes/at s 0)) (= 0x4B (bytes/at s 1)) (= 0x45 (bytes/at s 2)) (= 0x4C (bytes/at s 3)))))
      nil
      (let [version (bytes/read-u32le s 4)
            pc (bytes/read-u32le s 8)
            bc (bytes/read-u32le s 12)]
        (if (< n (+ 16 (* 32 pc) (* 32 bc)))
          nil
          (let [hexes (fn [from k] (mapv (fn [i] (bytes/hex-at s (+ from (* 32 i)) 32)) (range k)))]
            {:version version
             :prior-shas (hexes 16 pc)
             :branch-shas (hexes (+ 16 (* 32 pc)) bc)}))))))

(defn build-skeleton
  "the skeleton blob (a byte string) of two vectors of 64-character hex SHAs: the header and each SHA's bytes, joined once"
  [prior-shas branch-shas]
  (let [p (vec (or prior-shas []))
        b (vec (or branch-shas []))]
    (bytes/join
      (into [(bytes/of-ints (into (into (into -SKEL-MAGIC-BYTES (-u32le 1)) (-u32le (count p))) (-u32le (count b))))]
            (map bytes/unhex (concat p b))))))

(defn parseSkeleton [bytes] (parse-skeleton bytes))
(defn buildSkeleton [priorShas branchShas] (build-skeleton priorShas branchShas))

;; ── the wire: one `fetch` op, small JSON in and out ─────────────────

(defn- -parse-json-lenient [raw]
  (if (and (string? raw) (> (count raw) 0))
    (try (json/read-str raw) (catch :default _ nil))
    nil))

(defn- -wire-result [status body method url throw-on-error]
  (if (and throw-on-error (or (< status 200) (>= status 300)))
    (throw (ex-info (str "HTTP " status " " method " " url) {:status status :body body}))
    {:status status :body body}))

(defn- -json-result [method url resp throw-on-error]
  (if (contains? resp :error)
    (throw (ex-info (str "fetch " method " " url " failed: " (:error resp)) {:error (:error resp)}))
    (-wire-result (:status resp) (-parse-json-lenient (:body resp)) method url throw-on-error)))

(defn- -request-json [config method url headers body-str throw-on-error]
  (let [f (-opt config :fetch nil)
        init {:method method :headers headers :body body-str}]
    (-json-result method url (if f (f url init) (host/fetch url init)) throw-on-error)))

(defn- -responses
  "the responses of `reqs` ([url init] each), in their order: through the config's :fetch one by one when it carries
   one, else the host's, in flight together (vs.host/fetch-all)"
  [config reqs]
  (let [f (-opt config :fetch nil)]
    (if f (mapv (fn [[u i]] (f u i)) reqs) (host/fetch-all reqs))))

;; ── URL builders ────────────────────────────────────────────────────

(defn- -atom-url [config path]
  (str (-opt config :endpoint) "/v1/domains/" (-opt config :domain-id)
       "/atoms/" (-opt config :atom-id) (if (nil? path) "" path)))

(defn- -domain-url [config path]
  (str (-opt config :endpoint) "/v1/domains/" (-opt config :domain-id) (if (nil? path) "" path)))

(defn- -auth-headers [config]
  {"Authorization" (str "Bearer " (-opt config :api-key))
   "Content-Type" "application/json"})

(defn- -atom-body [config]
  (json/write-str {"atom_id" (-opt config :atom-id)}))

;; ── atom lifecycle ──────────────────────────────────────────────────

(defn create-atom
  "creates the atom: {:status \"ok\" :epoch n} — n the atom's epoch as the broker answers it (0 for a new atom, an
   existing atom's own: coordinator.cljs:223-240); {:status \"error\" …} on a non-200 2xx; a non-2xx throws"
  [config]
  (let [resp (-request-json config "POST" (-atom-url config "/create") (-auth-headers config) (-atom-body config) true)]
    {:status (if (= (:status resp) 200) "ok" "error") :epoch (-or0 (-bget (:body resp) "epoch" ":epoch"))}))

(defn deref-atom
  "the atom's {:root-key :root-blob :atom-blob :epoch :lease-id :lease-ttl :root-count :skeleton-blob :skeleton-sha
   :freelist-sha :freelist-blob :graft-sha} (production's deref, coordinator.cljs:292-330; a field the broker omits
   reads nil); blobs are byte strings"
  [config]
  (let [resp (-request-json config "POST" (-atom-url config "/deref") (-auth-headers config) (-atom-body config) true)
        body (:body resp)]
    {:root-key (-bget body "root_key" ":root-key")
     :root-blob (-decode-blob-field (-bget body "root_blob" ":root-blob"))
     :atom-blob (-decode-blob-field (-bget body "atom_blob" ":atom-blob"))
     :epoch (-or0 (-bget body "epoch" ":epoch"))
     :lease-id (-bget body "lease_id" ":lease-id")
     :lease-ttl (-bget body "lease_ttl" ":lease-ttl")
     :root-count (-or0 (-bget body "root_count" ":root-count"))
     :skeleton-blob (-decode-blob-field (-bget body "skeleton_blob" ":skeleton-blob"))
     :skeleton-sha (-bget body "skeleton_sha" ":skeleton-sha")
     :freelist-sha (-bget body "freelist_sha" ":freelist-sha")
     :freelist-blob (-decode-blob-field (-bget body "freelist_blob" ":freelist-blob"))
     :graft-sha (-bget body "graft_sha" ":graft-sha")}))

;; ── CAS root ────────────────────────────────────────────────────────
;; 200 -> {:status "ok" :epoch} · 409 -> {:status "conflict" …} · 403 -> {:status "denied" :reason :by} (the pre-CAS
;; validator veto — aegis spec gate, IAM, metering — so a caller tells a policy deny from a network failure). Anything
;; else throws. The :witnesses envelope stays ABSENT from the wire when the caller omits it (the pre-aegis wire shape).

(defn- -put-some [m k v] (if (nil? v) m (assoc m k v)))

(defn cas-root
  "compare-and-swap of the atom's root key; req {:old-key :new-key :root-blob :root-count :retired-keys :atom-blob
   :skeleton-blob :skeleton-sha :graft-sha :witnesses}"
  [config req]
  (let [root-blob (-opt req :root-blob)
        rk (-opt req :retired-keys)
        body (-> {"atom_id" (-opt config :atom-id)
                  "old_key" (-opt req :old-key)
                  "new_key" (-opt req :new-key)
                  "root_blob" (if (nil? root-blob) nil (base64-encode root-blob))
                  "root_count" (-opt req :root-count 0)
                  "retired_keys" (if (sequential? rk) (vec rk) [])}
                 (-put-some "atom_blob" (let [x (-opt req :atom-blob)] (if (nil? x) nil (base64-encode x))))
                 (-put-some "skeleton_blob" (let [x (-opt req :skeleton-blob)] (if (nil? x) nil (base64-encode x))))
                 (-put-some "skeleton_sha" (-opt req :skeleton-sha))
                 (-put-some "graft_sha" (-opt req :graft-sha))
                 (-put-some "witnesses" (-opt req :witnesses)))
        ;; 409 is expected (CAS conflict), not an error — no throw-on-error.
        resp (-request-json config "POST" (-atom-url config "/cas-root") (-auth-headers config) (json/write-str body) false)
        status (:status resp)
        rb (:body resp)]
    (cond
      (= status 200) {:status "ok" :epoch (-or0 (-bget rb "epoch" ":epoch"))}
      ;; production's 409 (coordinator.cljs:386-396): current_key, current_epoch and the stored blobs
      (= status 409) {:status "conflict"
                      :current-key (-bget rb "current_key" ":current-key")
                      :current-epoch (-bget rb "current_epoch" ":current-epoch")
                      :root-blob (-decode-blob-field (-bget rb "root_blob" ":root-blob"))
                      :skeleton-blob (-decode-blob-field (-bget rb "skeleton_blob" ":skeleton-blob"))
                      :skeleton-sha (-bget rb "skeleton_sha" ":skeleton-sha")
                      :freelist-sha (-bget rb "freelist_sha" ":freelist-sha")
                      :freelist-blob (-decode-blob-field (-bget rb "freelist_blob" ":freelist-blob"))
                      :graft-sha (-bget rb "graft_sha" ":graft-sha")
                      :graft-chain (-bget rb "graft_chain" ":graft-chain")}
      ;; production's 403 (coordinator.cljs:358-368): {status denied reason detail}
      (= status 403) {:status "denied"
                      :reason (let [r (-bget rb "reason" ":reason")] (if (nil? r) "denied" r))
                      :detail (-bget rb "detail" ":detail")
                      :by (-bget rb "by" ":by")}
      :else (throw (ex-info (str "CAS root failed: HTTP " status) {:status status :body rb})))))

;; ── release reader lease (best-effort; non-2xx is not an error here) ─

(defn release-reader
  [config lease-id]
  (-request-json config "POST" (-domain-url config "/release-reader") (-auth-headers config)
                 (json/write-str {"lease_id" lease-id}) false)
  {:status "ok"})

;; ── presigned URLs (B-creds, WIRE.md §8): the broker's /presign is the only way to a blob URL ─────────────────

(def -presign-cache (atom {}))   ;; "<endpoint>|<domain>|<mode>|<sha>" -> {:url :until} (string keys: a vector key misses on this leg)
(def PRESIGN-BATCH 100)
(def PRESIGN-TTL 300)

(defn- -mode [m]
  (let [s (clojure.string/lower-case (str (if (keyword? m) (name m) m)))]
    (cond (or (= s "write") (= s "put")) "write"
          (= s "delete") "delete"
          (= s "head") "head"
          :else "read")))

(defn presign
  "{sha url} for every sha: POST /v1/domains/:d/presign {keys mode ttl} (mode read | write | delete | head — a method
   name is read too), batched PRESIGN-BATCH keys a call (the broker's cap) with the calls in flight together, each URL
   cached until 30 s before its ttl (the broker's, else PRESIGN-TTL); a non-2xx throws"
  ([config mode shas] (presign config mode shas PRESIGN-TTL))
  ([config mode shas ttl]
   (let [mode (-mode mode)
         now (System/currentTimeMillis)
         prefix (str (-opt config :endpoint) "|" (-opt config :domain-id) "|" mode "|")
         cache (deref -presign-cache)
         cached (reduce (fn [acc sha]
                          (let [e (get cache (str prefix sha))]
                            (if (and e (< now (:until e))) (assoc acc sha (:url e)) acc)))
                        {} shas)
         missing (vec (remove (fn [sha] (contains? cached sha)) (distinct shas)))]
     (if (empty? missing)
       cached
       ;; the batches are in flight together (-responses): a call's time barely depends on its key count, so a level of
       ;; 300 keys cost three presign round trips one after another (MEASURED 2026-10-27 against a deployed broker: 1 key
       ;; and 100 keys alike, 0.5-1.3 s a call from this box)
       (let [url (-domain-url config "/presign")
             hs (-auth-headers config)
             batches (mapv vec (partition-all PRESIGN-BATCH missing))
             resps (-responses config (mapv (fn [ks] [url {:method "POST" :headers hs
                                                            :body (json/write-str {"keys" ks "mode" mode "ttl" ttl})}])
                                            batches))]
         (reduce (fn [acc [ks raw]]
                   (let [resp (-json-result "POST" url raw true)
                         urls (or (-bget (:body resp) "urls" ":urls") {})
                         got-ttl (let [x (-bget (:body resp) "ttl" ":ttl")] (if (number? x) x ttl))
                         until (+ now (* 1000 (max 1 (- got-ttl 30))))]
                     (doseq [k ks]
                       (let [u (get urls k)]
                         (when (string? u) (swap! -presign-cache assoc (str prefix k) {:url u :until until}))))
                     (merge acc (select-keys urls ks))))
                 cached (map vector batches resps)))))))

(defn presigner
  "the URL supplier a blob-io config carries as :presign — (fn [mode shas] {sha url}) over this broker config"
  [config]
  (fn [mode shas] (presign config mode shas)))

(defn reset-presign-cache! [] (reset! -presign-cache {}) nil)

;; ── renew a reader lease (P11; this port's Worker route, WIRE.md §2) ─────────────────────────────────────────────

(defn renew-lease
  "POST /v1/domains/:d/renew-lease {lease_id}: {:status \"ok\" :lease-ttl n} for a live lease, {:status \"not-found\"}
   for an expired or unknown one (a 404 is an answer, not an error)"
  [config lease-id]
  (let [resp (-request-json config "POST" (-domain-url config "/renew-lease") (-auth-headers config)
                            (json/write-str {"lease_id" lease-id}) false)]
    (if (= 200 (:status resp))
      {:status "ok" :lease-ttl (-bget (:body resp) "lease_ttl" ":lease-ttl")}
      {:status "not-found"})))

(defn createAtom [config] (create-atom config))
(defn derefAtom [config] (deref-atom config))
(defn casRoot [config req] (cas-root config req))
(defn releaseReader [config lease-id] (release-reader config lease-id))
