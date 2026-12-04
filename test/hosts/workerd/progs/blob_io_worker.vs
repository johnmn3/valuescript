(ns blob-io-worker
  "L14 C1/C2/C8 inside a Cloudflare Worker (workerd): vs.net.blob-io over the Worker's `fetch` op (src/hosts/cloudflare/wasi.mjs,
   a JSPI-suspended platform fetch) against the sim's object store at $STORE_URL (vs/test-hosts/vs_blobstore.py). The same
   cases as vs/test-hosts/progs/blob_io.vs (PUT then GET by presigned URL straight to the store, the SHA index, ciphertext in
   the store, the address check, a 404), answered as one JSON object on GET /run. The binary PUT is the wrapper's
   `:body-as :b64` path (the fetch op's 8th argument). VSv1: 1b37d45e:src/vs/net/blob_io.js, src/vs/eve/crypto.js."
  (:require [vs.http-server :as server]
            [vs.net.blobs :as b]
            [vs.base.bin :as bytes]   ; binaries: string-blob and read-block-bytes answer one (U1b, 99f3ed55453)
            [vs.net.blobs :as walk]
            [vs.net.wire :as coord]
            [vs.cljs.json :as json]))

;; a blob is a block's wire form (WIRE.md §7): the bytes travel as string VALUE blobs the kernel adopts
(def raw (vec (concat (range 256) (map (fn [i] (mod (* i 37) 256)) (range 44)))))
(def data (walk/string-blob (bytes/of-ints raw)))
(def ctx {:gak (vec (range 100 132)) :nonce (vec (range 1 17)) :page-id 3 :slot-idx 1})

(defn- outcome [f re]
  (try (f) "ACCEPTED"
       (catch Exception e (if (re-find re (ex-message e)) "refused" (str "other " (ex-message e))))))

(defn run []
  ;; B-creds (WIRE.md §8): no key, no secret — presigned URLs from the broker's /presign (the store stand-in serves it)
  (let [cfg {:presign (coord/presigner {:endpoint (System/getenv "STORE_URL") :domain-id "store" :api-key ""})}
        sha (b/sha256-hex data)
        rdata (walk/string-blob (bytes/of-ints (reverse raw)))
        esha (b/sha256-hex rdata)
        put (b/upload-blob nil cfg sha data)
        off (b/fetch-blob nil sha cfg)
        got (= (bytes/hex data) (bytes/hex (b/read-block-bytes nil off (bytes/len data))))
        idx (= (b/fetch-blob nil sha cfg) (b/sha-index-lookup nil sha))
        _ (b/upload-blob nil cfg esha rdata ctx)
        eoff (b/fetch-blob nil esha cfg ctx)
        egot (= (bytes/hex rdata) (bytes/hex (b/read-block-bytes nil eoff (bytes/len rdata))))]
    {:sha sha :esha esha :put (if (nil? put) "ok" "?") :get got :index idx :enc-get egot
     :tamper (outcome (fn [] (b/fetch-blob nil (System/getenv "TAMPER_SHA") cfg)) #"blob hash mismatch")
     :missing (outcome (fn [] (b/fetch-blob nil (apply str (repeat 64 "0")) cfg)) #"-> 404")}))

(defn handler [req]
  (if (= "/run" (:uri req))
    {:status 200 :headers {"content-type" "application/json"} :body (json/write-str (run))}
    {:status 404 :headers {"content-type" "text/plain"} :body "not here"}))

(server/serve handler)
