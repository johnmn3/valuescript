(ns tl-01b-blob-roundtrip-test
  "tl-01b blob-upload-download-roundtrip — a blob adopted by the kernel (`loadBlobIntoSlab`, the kernel's adopt row)
   reads back byte-identical (`readBlockBytes`), for a 1 KB deterministic payload, the empty payload and a 1-byte one.
   A blob is a block's wire form (eve's doc/network-atoms/WIRE.md §7): each payload travels as a string VALUE blob
   (vs.base.net.walk/string-blob), which the kernel rebuilds as that string. VSv1 contract: test/vs/net/blob_io_test.vs
   @ 1b37d45e (its injected slab platform is gone: the kernel's rows are the one form, IMPL-PLAN.md §4.4)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.net.blobs :as b]
            [vs.base.bin :as bytes]
            [vs.net.blobs :as walk]
            [tl-fixtures :as fx]))

(deftest tl-01b-blob-upload-download-roundtrip
  (testing "adopt -> read round-trips byte-identical payloads"
    (doseq [[label payload] [["1KB deterministic" (fx/prng-byte-string 42 1024)]
                             ["empty" ""]
                             ["1-byte" "x"]]]
      (let [blob (walk/string-blob payload)
            sha (b/sha256Hex blob)
            offset (b/loadBlobIntoSlab nil sha blob)]
        (is (= (bytes/hex blob) (bytes/hex (b/readBlockBytes nil offset (bytes/len blob))))
            (str label " payload round-trips byte-identical"))
        (is (= (bytes/hex payload) (bytes/hex (b/readBlockBytes nil (+ offset 24) (bytes/len (bytes/bin payload)))))
            (str label " payload's bytes sit where a string's do (@24)"))))))
