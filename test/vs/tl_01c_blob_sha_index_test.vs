(ns tl-01c-blob-sha-index-test
  "tl-01c blob-sha-index-consistency — the kernel's SHA table dedups: the same blob adopted twice resolves to the same
   block; distinct blobs to distinct blocks; a lookup by key answers the block; a miss answers nil. VSv1 contract:
   test/vs/net/blob_io_test.vs @ 1b37d45e (its in-program index is gone: the kernel's table is the one form)."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.net.blob-io :as b]
            [vs.net.walk :as walk]
            [tl-fixtures :as fx]))

(deftest tl-01c-blob-sha-index-consistency
  (testing "identical blobs dedup to one block"
    (let [p1 (walk/string-blob (fx/prng-byte-string 7 256))
          p2 (walk/string-blob (fx/prng-byte-string 7 256))   ; same seed -> same bytes
          p3 (walk/string-blob (fx/prng-byte-string 8 256))   ; different seed -> different bytes
          o1 (b/loadBlobIntoSlab nil (b/sha256Hex p1) p1)
          o2 (b/loadBlobIntoSlab nil (b/sha256Hex p2) p2)
          o3 (b/loadBlobIntoSlab nil (b/sha256Hex p3) p3)]
      (is (= (b/sha256Hex p1) (b/sha256Hex p2)))
      (is (not= (b/sha256Hex p1) (b/sha256Hex p3)))
      (is (= o1 o2) "identical blobs share the block")
      (is (not= o1 o3) "distinct blobs get distinct blocks")
      (is (= o1 (b/shaIndexLookup nil (b/sha256Hex p1))))
      (is (= o3 (b/shaIndexLookup nil (b/sha256Hex p3))))))
  (testing "a miss answers nil (the documented miss contract)"
    (is (nil? (b/shaIndexLookup nil (b/sha256Hex (fx/prng-byte-string 99 64)))))))
