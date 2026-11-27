(ns u1b-blobs-bytes-test
  "U1b (INSPECT-SIMULATOR-PLAN U1b; docs/chicory-selfhost/U1b-BYTE-STRINGS-INVENTORY.md): vs.base.net.blobs reads its
   bytes in place — a byte string, a binary or a vector of 0..255 — and joins a vector with of-ints, never `str`. Before:
   `(apply str (map byte v))`, a text join that since B1 drops a leading 0x01 and rewrites a split surrogate pair, so a
   vector led by 0x01 hashed the wrong bytes. The expected digests are Python's hashlib over the same bytes."
  (:require [clojure.test :refer [deftest is]]
            [vs.base.net.blobs :as b]))

(deftest sha256-hex-of-every-representation
  (is (= "039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81" (b/sha256-hex [1 2 3]))
      "a vector led by 0x01: every byte hashed")
  (is (= "4bc70b29288003391f10c8b8f99490b12a483cd12bd3b498dbc097057fb3de69" (b/sha256-hex [1 1 0xD8 0]))
      "0x01 0x01 then a lone surrogate's lead byte: as given")
  (is (= "039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81" (b/sha256-hex (binary 1 2 3)))
      "a binary: its bytes"))

(deftest extcid-round-trip-in-place
  (let [sha "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
        slot (b/encode-extcid {:page-cid (vec (range 1 17)) :inner-offset 70000 :flags 1 :sha sha})
        d (b/decode-extcid slot)]
    (is (= 64 (count slot)))
    (is (= (vec (range 1 17)) (:page-cid d)))
    (is (= 70000 (:inner-offset d)))
    (is (= 1 (:flags d)))
    (is (= sha (:sha d)))
    (is (= d (b/decode-extcid (apply binary slot))) "a binary slot decodes the same")))
