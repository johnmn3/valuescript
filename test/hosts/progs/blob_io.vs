(ns blob-io-prog
  "L14 C1/C2/C8 on a real host: vs.net.blob-io over the host's `fetch` op against the sim's object store at
   $STORE_PORT (vs/test-hosts/vs_blobstore.py: workerd/progs/blob_store.vs on workerd). The first round's skipped PT-06 (network fetch by SHA, upload, the SHA index)
   and PT-14 (blob encryption) contracts, VSv1 1b37d45e:src/vs/net/blob_io.js fetchBlob / uploadBlob and
   src/vs/eve/crypto.js encryptBlob: a blob is PUT and GOT by presigned URL straight to the store (rule 4), its address
   is the SHA-256 of its plaintext and is checked on fetch, a second fetch is served from the SHA index, an encrypted
   blob is stored as ciphertext and decrypts on fetch, and bytes that do not hash to the address are refused.
   One line per case; the driver checks the lines and the store's request log."
  (:require [vs.net.blobs :as b]
            [vs.net.crypto :as bc]
            [vs.base.bin :as bytes]   ; binaries: string-blob and read-block-bytes answer one (U1b, 99f3ed55453)
            [vs.net.blobs :as walk]
            [vs.net.wire :as coord]))

;; B-creds (WIRE.md §8): the program holds no key and no secret — its blob URLs come presigned from the broker's
;; /presign, which the store stand-in serves at /v1/domains/store/presign
(def cfg {:presign (coord/presigner {:endpoint (str "http://127.0.0.1:" (System/getenv "STORE_PORT")) :domain-id "store" :api-key ""})})

;; a blob is a block's wire form (WIRE.md §7): these bytes travel as a string VALUE blob the kernel adopts
;; (vs.base.net.walk/string-blob) — 256 bytes, every value 0..255 once (binary: the wire must be lossless), then 44 more
(def raw (vec (concat (range 256) (map (fn [i] (mod (* i 37) 256)) (range 44)))))
(def data (walk/string-blob (bytes/of-ints raw)))
(def sha (b/sha256-hex data))

(println (str "sha:" sha))
(println (str "put:" (if (nil? (b/upload-blob nil cfg sha data)) "ok" "?")))
(let [off (b/fetch-blob nil sha cfg)]
  (println (str "get:" (if (= (bytes/hex data) (bytes/hex (b/read-block-bytes nil off (bytes/len data)))) "equal" "DIFFERENT"))))
(let [off (b/fetch-blob nil sha cfg)]
  (println (str "index:" (if (= off (b/sha-index-lookup nil sha)) "hit" "miss"))))

(def ctx {:gak (vec (range 100 132)) :nonce (vec (range 1 17)) :page-id 3 :slot-idx 1})
(def rdata (walk/string-blob (bytes/of-ints (reverse raw))))
(def esha (b/sha256-hex rdata))
(println (str "esha:" esha))
(b/upload-blob nil cfg esha rdata ctx)
(let [off (b/fetch-blob nil esha cfg ctx)]
  (println (str "enc-get:" (if (= (bytes/hex rdata) (bytes/hex (b/read-block-bytes nil off (bytes/len rdata)))) "equal" "DIFFERENT"))))

(println (str "tamper:" (try (b/fetch-blob nil (System/getenv "TAMPER_SHA") cfg) "ACCEPTED"
                             (catch Exception e (if (re-find #"blob hash mismatch" (ex-message e)) "refused" (str "other " (ex-message e)))))))
(println (str "missing:" (try (b/fetch-blob nil (apply str (repeat 64 "0")) cfg) "ACCEPTED"
                              (catch Exception e (if (re-find #"-> 404" (ex-message e)) "404" (str "other " (ex-message e)))))))
