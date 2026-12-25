(ns u1b-crypto-binary-test
  "U1b step 2 (INSPECT-SIMULATOR-PLAN U1b; docs/chicory-selfhost/U1b-BYTE-STRINGS-INVENTORY.md, kernel rows): the
   kernel's crypto and base64 rows take the binary (B1) as well as a byte string, read its bytes in place, and answer in
   kind — binary data in, binary out. The data holds bytes >= 0x80 (the UTF-8 of \"héllo\", then FF 00). The expected
   digest and base64 are Python's hashlib / base64 over the same bytes."
  (:require [clojure.test :refer [deftest is]]
            [vs.base.bin :as bin]))

(def BYTES (binary (vs.core/rt-b64-decode "aMOpbGxv/wA=")))   ; 68 c3 a9 6c 6c 6f ff 00
(defn- hex [x] (bin/hex x))   ; a binary, or a byte string (taken as one)
(def KEY (binary (vs.core/rt-b64-decode "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")))   ; 00..1f
(def IV16 (binary (vs.core/rt-b64-decode "oKGio6SlpqeoqaqrrK2urw==")))                      ; a0..af
(def IV12 (binary (vs.core/rt-b64-decode "sLGys7S1tre4ubq7")))                              ; b0..bb

(deftest u1b-sha256-binary
  (let [d (vs.core/rt-crypto-sha256 BYTES)]
    (is (binary? d) "a binary in, a binary out")
    (is (= 32 (count d)))
    (is (= "1d9b9f05ce1d56d9d2570af8cc2c8b198bab1bc79f155aed1758984344296724" (hex d)) "hashlib.sha256")
    (is (= (hex d) (hex (vs.core/rt-crypto-sha256 (vs.core/rt-bin-str BYTES)))) "the same bytes as a byte string")))

(deftest u1b-aes-ctr-binary
  (let [c (vs.core/rt-crypto-aes-ctr KEY IV16 BYTES)]
    (is (binary? c))
    (is (= 8 (count c)))
    (is (not= (hex c) (hex BYTES)))
    (is (= (hex BYTES) (hex (vs.core/rt-crypto-aes-ctr KEY IV16 c))) "CTR twice is the identity")
    (is (= (hex c) (hex (vs.core/rt-crypto-aes-ctr (vs.core/rt-bin-str KEY) (vs.core/rt-bin-str IV16)
                                                   (vs.core/rt-bin-str BYTES))))
        "the byte-string row answers the same bytes")))

(deftest u1b-aead-binary
  (let [aad (binary 1 2 3)
        c (vs.core/rt-crypto-aead-seal KEY IV12 aad BYTES)]
    (is (binary? c))
    (is (= 24 (count c)) "ciphertext and the 16-byte tag")
    (let [p (vs.core/rt-crypto-aead-open KEY IV12 aad c)]
      (is (binary? p))
      (is (= (hex BYTES) (hex p))))
    (is (nil? (vs.core/rt-crypto-aead-open KEY IV12 (binary 9) c)) "another aad: the tag refuses it")))

(deftest u1b-b64-encode-binary
  (is (= "aMOpbGxv/wA=" (vs.core/rt-b64-encode BYTES)) "base64.b64encode")
  (is (= (vs.core/rt-b64-encode (vs.core/rt-bin-str BYTES)) (vs.core/rt-b64-encode BYTES))))
