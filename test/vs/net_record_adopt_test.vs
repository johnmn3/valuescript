;; vs-test-timeout: 300 — MEASURED 2026-12-08 on pair 0d6e0e4e0ee, --jobs 1: compile ~288 s, run ~90 s (timed out at the 60 s default; 21/21 at 600)
(ns net-record-adopt-test
  "A RECORD off the wire (eve.net.route kind 4: image ‖ band, its seal SHA-256(image ‖ band), aegis FORMAT.md §2.6) is
   adopted by the kernel under its key with its band (vs.core/rt-block-adopt-record!, attest.vs eve_block_adopt_record):
   the block rebuilt carries the band and its ATTESTED bits, its re-seal is the record's digest, and an edited band is
   refused by that seal.

   Before (read at valuescript 67b2217025f, 2026-12-08): the kernel had no attested adopt. eve_block_adopt checks
   sha256(image) = key, and a record's key is SHA-256(image ‖ band), so every record a peer fetched answered -2 and no
   chat message written by one handle could be read by another. The row this file calls did not exist."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bytes]
            [vs.base.net.walk :as bw]
            [vs.net.blobs :as walk]
            [vs.base.net.snapshot :as snap]
            [vs.aegis.header :as h]))

(def ^:private ATTESTED 2048)   ;; extcid.vs EXTCID_F_ATTESTED

(defn- by-content
  "the value adopted under key (64 hex), read through a slot that names it by content (vs.base.net.tree/open's read)"
  [key]
  (vs.core/rt-slot-value (snap/slot key)))

(deftest a-record-is-adopted-with-its-band
  (let [rec (hash-map :id "m2" :author "bob" :text "adopted")
        rc (h/attest! rec {:epoch 4 :spec-id (bytes/of-ints (repeat 32 5)) :evaluator (bytes/of-ints (repeat 16 9))
                           :group-root (bytes/of-ints (repeat 32 7)) :principal-commit nil})
        w (walk/walk-all {:messages [rec]} (fn [_] false))
        k (first (keys (:bands w)))
        img (get (:blocks w) k)
        band (get (:bands w) k)
        edited (bytes/of-ints (update (vec (bytes/ints band)) 0 bit-xor 1))]
    (is (= 0 rc) "the record is attested")
    (is (= 128 (bytes/len band)) "the walk banks its band")
    (testing "refused before anything is adopted under the key"
      (is (= -2 (vs.core/rt-block-adopt-record! img edited k)) "a band edited is refused by the record's seal")
      (is (= -2 (vs.core/rt-block-adopt! img k)) "the image alone does not hash to the record's key")
      (is (= -5 (vs.core/rt-block-adopt-record! img (bytes/of-ints (repeat 64 0)) k)) "a band of another width")
      (is (nil? (vs.core/rt-block-lookup k)) "nothing adopted"))
    (testing "every block of the holder adopted under its key, the record with its band"
      (doseq [[k2 b] (:blocks w)]
        (let [off (if (= k2 k)
                    (vs.core/rt-block-adopt-record! b band k2)
                    (vs.core/rt-block-adopt! b k2))]
          (is (pos? off) (str "block " (subs k2 0 12) " adopted"))))
      (is (= (vs.core/rt-block-lookup k) (vs.core/rt-block-adopt-record! img band k)) "a key adopted answers its block"))
    (testing "the record read by content is the record written"
      (let [v (by-content k)
            holder (by-content (:root w))]
        (is (= rec v) "the same entries, the same band")
        (is (= {:messages [rec]} holder) "the holder reads it beneath")
        (is (= (bytes/hex band) (bytes/hex (bw/band-at (vs.core/rt-addr v)))) "its header holds the band")
        (is (pos? (bit-and (h/header-flags v) ATTESTED)) "FLAGS has ATTESTED")
        (is (= 1 (h/seal-verify v)) "its digest recomputed is its key")))))
