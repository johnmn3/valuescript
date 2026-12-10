(ns vs.net.blobs
  "vs.net.blobs — the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L8): eve.net.blobs's every public name
   (eve's implementation, eve.net's bytes: eve.bin binaries since eve's U2, 2026-12-09), and the names the old VS namespaces (vs.base.net.blobs, vs.base.net.walk, bases) offered that eve's do not
   take. A name both define is eve's here; a caller of the old meaning (a byte string) stays on the base until U1b moves it
   onto the binary. A program names this namespace."
  (:refer-clojure :exclude [key-of address-ok? PARALLEL fetch-blocks upload-blocks with-routes address-of learn! attest-of attested-bands band-of-seal learn-bands! PREFETCH-MAX URL-MARGIN-MS sha256-hex sha256Hex sha-index-lookup shaIndexLookup blob-url blobUrl load-blob-into-slab read-block-bytes loadBlobIntoSlab readBlockBytes fetch-blob fetch-raw fetch-images fetch-tree fetchBlob fetchBlobSync upload-blob uploadBlob upload-all upload-blobs uploadBlobs fetch-blob-batch fetchBlobBatch EXTCID-SIZE encode-extcid decode-extcid base T-MAP T-HAMT T-COLL T-VEC T-LIST popcount* xor-ee TIER2-SPAN value-canon string-blob slot-positions child-keys CANON-REASONS check-canonical! T-STRUCT walk-block! adopted? value-key walk walk-all delta upload!])
  (:require [eve.net.blobs :as e]
            [vs.base.net.blobs :as b0]
            [vs.base.net.walk :as b1]))

;; eve.net.blobs
(def key-of e/key-of)
(def address-ok? e/address-ok?)
(def PARALLEL e/PARALLEL)
(def fetch-blocks e/fetch-blocks)
(def upload-blocks e/upload-blocks)
(def with-routes e/with-routes)       ;; the v2 wire's route index (eve WIRE.md §5, §7): {seal → XXH3-128 address}
(def address-of e/address-of)
(def learn! e/learn!)
;; since eve's U2 (2026-12-09): a record's attestation travels beside its image, no longer in the image's metadata (an
;; eve.bin binary carries none) — attest-of cfg answers the attestation of a record cfg's band index holds
(def attest-of e/attest-of)
(def attested-bands e/attested-bands)
(def band-of-seal e/band-of-seal)
(def learn-bands! e/learn-bands!)
(def PREFETCH-MAX e/PREFETCH-MAX)
(def URL-MARGIN-MS e/URL-MARGIN-MS)

;; what the old net.blobs offered (its names that eve's do not take), through vs.base.net.blobs
(def sha256-hex b0/sha256-hex)
(def sha256Hex b0/sha256Hex)
(def sha-index-lookup b0/sha-index-lookup)
(def shaIndexLookup b0/shaIndexLookup)
(def blob-url b0/blob-url)
(def blobUrl b0/blobUrl)
(def load-blob-into-slab b0/load-blob-into-slab)
(def read-block-bytes b0/read-block-bytes)
(def loadBlobIntoSlab b0/loadBlobIntoSlab)
(def readBlockBytes b0/readBlockBytes)
(def fetch-blob b0/fetch-blob)
(def fetch-raw b0/fetch-raw)
(def fetch-images b0/fetch-images)
(def fetch-tree b0/fetch-tree)
(def fetchBlob b0/fetchBlob)
(def fetchBlobSync b0/fetchBlobSync)
(def upload-blob b0/upload-blob)
(def uploadBlob b0/uploadBlob)
(def upload-all b0/upload-all)
(def upload-blobs b0/upload-blobs)
(def uploadBlobs b0/uploadBlobs)
(def fetch-blob-batch b0/fetch-blob-batch)
(def fetchBlobBatch b0/fetchBlobBatch)
(def EXTCID-SIZE b0/EXTCID-SIZE)
(def encode-extcid b0/encode-extcid)
(def decode-extcid b0/decode-extcid)

;; what the old net.walk offered (its names that eve's do not take), through vs.base.net.walk
(def base b1/base)
(def T-MAP b1/T-MAP)
(def T-HAMT b1/T-HAMT)
(def T-COLL b1/T-COLL)
(def T-VEC b1/T-VEC)
(def T-LIST b1/T-LIST)
(def popcount* b1/popcount*)
(def xor-ee b1/xor-ee)
(def TIER2-SPAN b1/TIER2-SPAN)
(def value-canon b1/value-canon)
(def string-blob b1/string-blob)
(def slot-positions b1/slot-positions)
(def child-keys b1/child-keys)
(def CANON-REASONS b1/CANON-REASONS)
(def check-canonical! b1/check-canonical!)
(def T-STRUCT b1/T-STRUCT)
(def walk-block! b1/walk-block!)
(def adopted? b1/adopted?)
(def value-key b1/value-key)
(def walk b1/walk)
(def walk-all b1/walk-all)
(def delta b1/delta)
(def upload! b1/upload!)
