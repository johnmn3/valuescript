(ns net-run-test
  "L14 C2 (G7) — the coordinator's and blob-io's run tests are `.vs` tests, live. They are the PT-09 / PT-11 assertions
   the first round kept as comments in skipped Node tests: SHA-256(\"abc\"), the skeleton round trip, the SHA linkage of
   blobs (a blob is addressed by the hash of its plaintext; a fetch that returns other bytes is refused), and the wire
   shapes of the coordinator against a stand-in broker passed as the config's :fetch (the host's `fetch` op is the
   production transport). VSv1 contract: test/vs/net/coordinator_test.vs, blob_io_test.vs @ 1b37d45e."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.net.wire :as c]
            [vs.net.blobs :as b]
            [vs.base.bin :as bytes]   ; the binary (U1b: blobs are binaries)
            [vs.net.blobs :as walk]
            [vs.net.s3-sign :as s3]))

(def abc-sha "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

;; ── base64 (RFC 4648 §10) ───────────────────────────────────────────
(deftest base64-vectors
  (is (= "" (c/base64-encode "")))
  (is (= "Zg==" (c/base64-encode "f")))
  (is (= "Zm8=" (c/base64-encode "fo")))
  (is (= "Zm9v" (c/base64-encode "foo")))
  (is (= "Zm9vYg==" (c/base64-encode "foob")))
  (is (= "Zm9vYmE=" (c/base64-encode "fooba")))
  (is (= "Zm9vYmFy" (c/base64-encode "foobar")))
  (is (= (binary "foobar") (c/base64-decode "Zm9vYmFy")))
  (is (= (binary "fooba") (c/base64-decode "Zm9vYmE=")))
  (is (= (binary) (c/base64-decode ""))))

(deftest base64-all-bytes-roundtrip
  (let [bs (vec (range 256))
        s (apply str (map vs.core/byte bs))
        back (c/base64-decode (c/base64-encode s))]
    (is (= 256 (count back)))
    (is (= bs (mapv (fn [i] (binary-ubyte back i)) (range 256))))
    (is (= (c/base64-encode s) (c/base64-encode bs)))))

;; ── blobs: sha linkage ──────────────────────────────────────────────
(deftest blob-sha-is-the-address
  (is (= abc-sha (b/sha256-hex "abc")))
  (is (= abc-sha (b/sha256-hex [97 98 99])))
  (is (= (b/sha256-hex "abc") (s3/sha256Hex "abc")))
  (is (not= (b/sha256-hex "abc") (b/sha256-hex "abd"))))

;; a VALUE blob (vs.base.net.walk/string-blob): the only bytes the kernel adopts are a block's wire form (WIRE.md §7)
(def abc-blob (walk/string-blob "abc"))
(def abc-key (b/sha256-hex abc-blob))

(deftest the-kernel-adopts-a-value-blob
  (let [off (b/load-blob-into-slab nil abc-key abc-blob)]
    (is (> off 0))
    (is (= off (b/sha-index-lookup nil abc-key)) "the kernel's SHA table indexes it")
    (is (= off (b/load-blob-into-slab nil abc-key abc-blob)) "adopting it again answers the same block")
    (is (= (bytes/hex abc-blob) (bytes/hex (b/read-block-bytes nil off (bytes/len abc-blob)))) "its bytes are the blob")
    (is (thrown? Exception (b/load-blob-into-slab nil (b/sha256-hex "abc") "abc")) "bytes that are no block image are refused")))

;; a stand-in object store, as the host's fetch answers (vs.host THE WIRE: bytes cross as bytes): GET :as :bytes answers
;; the binary it holds by key (the last path segment), a PUT's binary :body is stored as it came
(defn- store [objs]
  (fn [url init]
    (let [key (last (clojure.string/split (first (clojure.string/split url #"\?")) #"/"))]
      (cond
        (= "PUT" (:method init))
        (do (swap! objs assoc key (bytes/bin (:body init))) {:status 200 :headers {} :body ""})
        (= "HEAD" (:method init))
        {:status (if (contains? (deref objs) key) 200 404) :headers {} :body ""}
        :else
        (let [o (get (deref objs) key)]
          (if (nil? o) {:status 404 :headers {} :body ""}
              {:status 200 :headers {} :body (if (= :bytes (:as init)) (bytes/bin o) (c/base64-encode o))}))))))

;; the URL supplier a client holds (B-creds): presigned URLs from the broker, never a key or a secret
(defn- supplier [mode shas]
  (into {} (map (fn [s] [s (str "https://store.example/bkt/" s "?X-Amz-Signature=sig&mode=" mode)]) shas)))

(def s3cfg {:presign supplier})

(deftest fetch-blob-verifies-the-address
  (let [lie-key (b/sha256-hex (walk/string-blob "not abc"))
        objs (atom {abc-key abc-blob lie-key (walk/string-blob "abc, but stored under another key")})
        cfg (assoc s3cfg :fetch (store objs))
        off (b/fetch-blob nil abc-key cfg)]
    (is (= (bytes/hex abc-blob) (bytes/hex (b/read-block-bytes nil off (bytes/len abc-blob)))) "the blob lands in the slab")
    (is (= off (b/fetch-blob nil abc-key cfg)) "a second fetch is the kernel table's")
    (is (thrown? Exception (b/fetch-blob nil lie-key cfg)) "bytes that do not hash to their address are refused")
    (is (nil? (b/sha-index-lookup nil lie-key)) "…and not indexed")
    (is (thrown? Exception (b/fetch-blob nil (apply str (repeat 64 "0")) cfg)) "a 404 is an error")))

(deftest upload-then-fetch
  (let [objs (atom {})
        cfg (assoc s3cfg :fetch (store objs))
        payload (walk/string-blob (bytes/of-ints [0 1 2 255 254 128 10 13]))
        sha (b/sha256-hex payload)]
    (b/upload-blob nil cfg sha payload)
    (is (= (bytes/hex payload) (bytes/hex (get (deref objs) sha))) "the bytes arrived as they were (binary survives)")
    (let [off (b/fetch-blob nil sha cfg)]
      (is (= (bytes/hex payload) (bytes/hex (b/read-block-bytes nil off (bytes/len payload))))))))

;; ── the coordinator's wire shapes against a stand-in broker ─────────
(def cfg {":endpoint" "https://coord.test" ":domain-id" "d1" ":atom-id" "a1" ":api-key" "k"})

(defn- broker [log answers]
  (fn [url init]
    (swap! log conj {:url url :init init})
    (let [path (subs url (count "https://coord.test"))
          a (get answers path)]
      (if (fn? a) (a init) a))))

(defn- json [m] (vs.cljs.json/write-str m))

(deftest create-and-deref
  (let [log (atom [])
        base "/v1/domains/d1/atoms/a1"
        answers {(str base "/create") {:status 200 :headers {} :body "{}"}
                 (str base "/deref") {:status 200 :headers {}
                                      :body (json {"root_key" "rk" "root_blob" "Zm9v" "epoch" 3 "lease_id" "L1" "root_count" 7})}}
        c' (assoc cfg :fetch (broker log answers))]
    (is (= {:status "ok" :epoch 0} (c/create-atom c')))
    (let [d (c/deref-atom c')]
      (is (= "rk" (:root-key d)))
      (is (= (binary "foo") (:root-blob d)) "blobs come back decoded, binaries")
      (is (= 3 (:epoch d)))
      (is (= "L1" (:lease-id d)))
      (is (= 7 (:root-count d)))
      (is (nil? (:skeleton-blob d))))
    (let [r (first (deref log))]
      (is (= "https://coord.test/v1/domains/d1/atoms/a1/create" (:url r)))
      (is (= "POST" (:method (:init r))))
      (is (= "Bearer k" (get (:headers (:init r)) "Authorization")))
      (is (= "application/json" (get (:headers (:init r)) "Content-Type")))
      (is (= {"atom_id" "a1"} (vs.cljs.json/read-str (:body (:init r))))))))

(deftest cas-root-outcomes
  (let [base "/v1/domains/d1/atoms/a1/cas-root"
        seen (atom nil)
        mk (fn [status body] (assoc cfg :fetch (fn [url init] (reset! seen init) {:status status :headers {} :body (json body)})))
        req {:old-key "k1" :new-key "k2" :root-blob "xyz" :root-count 2}]
    (is (= {:status "ok" :epoch 5} (c/cas-root (mk 200 {"epoch" 5}) req)))
    (let [b (vs.cljs.json/read-str (:body (deref seen)))]
      (is (= "k1" (get b "old_key")))
      (is (= "k2" (get b "new_key")))
      (is (= (c/base64-encode "xyz") (get b "root_blob")) "the root blob rides as base64")
      (is (= 2 (get b "root_count")))
      (is (= [] (get b "retired_keys")))
      (is (not (contains? b "witnesses")) "no witnesses envelope unless the caller gave one"))
    (let [r (c/cas-root (mk 409 {"current_key" "kc" "root_blob" "Zm9v" "current_epoch" 9}) req)]
      (is (= "conflict" (:status r)))
      (is (= "kc" (:current-key r)))
      (is (= (binary "foo") (:root-blob r)))
      (is (= 9 (:current-epoch r))))
    (let [r (c/cas-root (mk 403 {"reason" "quota" "by" "meter"}) req)]
      (is (= {:status "denied" :reason "quota" :by "meter"} (select-keys r [:status :reason :by]))
          "production's 403 also carries :detail (coordinator.cljs:358-368); this stand-in sends none"))
    (is (thrown? Exception (c/cas-root (mk 500 {}) req)))
    (let [mkw (assoc cfg :fetch (fn [_ init] (reset! seen init) {:status 200 :headers {} :body "{}"}))]
      (c/cas-root mkw (assoc req :witnesses {"w" 1}))
      (is (= {"w" 1} (get (vs.cljs.json/read-str (:body (deref seen))) "witnesses"))))))

(deftest non-2xx-throws-on-lifecycle-calls
  (let [c' (assoc cfg :fetch (fn [_ _] {:status 503 :headers {} :body ""}))]
    (is (thrown? Exception (c/create-atom c')))
    (is (thrown? Exception (c/deref-atom c')))
    (is (= {:status "ok"} (c/release-reader c' "L1")) "release-reader is best-effort")))

(deftest a-fetch-without-a-host-is-loud
  (is (thrown? Exception (c/create-atom cfg)) "no :fetch and no host: `no host serves op family :fetch`"))

(deftest presign-batches-and-caches
  (c/reset-presign-cache!)
  (let [log (atom [])
        c' (assoc cfg :fetch (fn [url init]
                               (swap! log conj {:url url :body (vs.cljs.json/read-str (:body init))})
                               (let [b (vs.cljs.json/read-str (:body init))]
                                 {:status 200 :headers {}
                                  :body (json {"urls" (into {} (map (fn [k] [k (str "https://s/bkt/" k "?sig&" (get b "mode"))]) (get b "keys")))
                                               "ttl" (get b "ttl")})})))
        shas (mapv (fn [i] (str (apply str (repeat 60 "a")) (if (< i 10) "000" (if (< i 100) "00" "0")) i)) (range 150))
        urls (c/presign c' :put shas)]
    (is (= 150 (count urls)))
    (is (= 2 (count (deref log))) "150 keys are two batches of at most 100")
    (is (= "https://coord.test/v1/domains/d1/presign" (:url (first (deref log)))))
    (is (= "write" (get (:body (first (deref log))) "mode")) ":put is the broker's write mode")
    (is (= 300 (get (:body (first (deref log))) "ttl")))
    (is (= 100 (count (get (:body (first (deref log))) "keys"))))
    (is (= (str "https://s/bkt/" (first shas) "?sig&write") (get urls (first shas))))
    (c/presign c' "write" (take 5 shas))
    (is (= 2 (count (deref log))) "the second call is the cache's: no request")
    (c/presign c' "read" (take 5 shas))
    (is (= 3 (count (deref log))) "another mode is another URL")
    (c/presign (assoc c' :domain-id "d2") "write" (take 5 shas))
    (is (= 4 (count (deref log))) "another domain is another URL")
    (is (= 5 (count ((c/presigner c') "write" (take 5 shas)))) "presigner is the supplier a blob-io config carries")
    (c/reset-presign-cache!)))

(deftest renew-lease-answers
  (let [c' (assoc cfg :fetch (fn [url init] {:status 200 :headers {} :body (json {"status" "ok" "lease_ttl" 60})}))]
    (is (= {:status "ok" :lease-ttl 60} (c/renew-lease c' "L1"))))
  (let [c' (assoc cfg :fetch (fn [url init] {:status 404 :headers {} :body (json {"status" "not-found"})}))]
    (is (= {:status "not-found"} (c/renew-lease c' "L1")) "a 404 is an answer, not a throw")))

(deftest release-reader-posts-the-lease
  (let [seen (atom nil)
        c' (assoc cfg :fetch (fn [url init] (reset! seen {:url url :init init}) {:status 200 :headers {} :body "{}"}))]
    (is (= {:status "ok"} (c/release-reader c' "lease-9")))
    (is (= "https://coord.test/v1/domains/d1/release-reader" (:url (deref seen))))
    (is (= {"lease_id" "lease-9"} (vs.cljs.json/read-str (:body (:init (deref seen))))))))
