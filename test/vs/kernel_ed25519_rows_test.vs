(ns kernel-ed25519-rows-test
  "#21 K (2026-12-08): the kernel's own SHA-512 and Ed25519 — vs.core/rt-crypto-sha512 and rt-crypto-ed25519-*
   (program_runtime.vs's rows over sha512.vs and ed25519.vs, spliced into kernel.vs). Vectors: FIPS 180-4 SHA-512(\"abc\")
   and RFC 8032 §7.1 TEST 1 (empty message) and TEST 2 (one byte 0x72). The group rows are held to the group's own
   identities: [1]B = B, [2]B = [1]B + [1]B, [L]B and [L]map(u0, u1) the identity (map-to-point clears the cofactor),
   and the encoding y = 2 is no point (x² = (y² − 1)/(d·y² + 1) is not a square mod p: Python, 2026-12-08)."
  (:require [clojure.test :refer [deftest is]]
            [vs.base.bin :as bin]))

(defn- bin [b64] (binary (vs.core/rt-b64-decode b64)))
(defn- hex [x] (bin/hex x))   ; a binary, or a byte string (taken as one)

(def SEED1 (bin "nWGxne/9WmC6hEr0kuwsxERJxWl7MmkZcDusAxyuf2A="))
(def SEED2 (bin "TM0Imyj/ltqdtsNG7BFOD1uKMZ81q6Yk2oz27U+4pvs="))
(def PUB1 "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
(def PUB2 "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")
(def SIG1 (str "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe"
               "24655141438e7a100b"))
(def SIG2 (str "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302a"
               "eeb00d291612bb0c00"))
(def MSG2 (binary 0x72))
(def B (bin "WGZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmY="))           ; the base point's encoding
(def ONE (bin "AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="))         ; 1 LE — also the identity's encoding
(def TWO (bin "AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="))         ; 2 LE — also y = 2, no point
(def L (bin "7dP1XBpjEljWnPei3vneFAAAAAAAAAAAAAAAAAAAABA="))           ; the group order, LE

(deftest k-sha512
  (let [d (vs.core/rt-crypto-sha512 (binary 0x61 0x62 0x63))]
    (is (binary? d) "a binary in, a binary out")
    (is (= (str "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d44"
                "23643ce80e2a9ac94fa54ca49f")
           (hex d)) "FIPS 180-4")
    (is (= (hex d) (hex (vs.core/rt-crypto-sha512 "abc"))) "the same bytes as a byte string")))

(deftest k-rfc8032-test1
  (let [pk (vs.core/rt-crypto-ed25519-public-key SEED1)
        sg (vs.core/rt-crypto-ed25519-sign SEED1 "")]
    (is (= PUB1 (hex pk)))
    (is (= SIG1 (hex sg)))
    (is (true? (vs.core/rt-crypto-ed25519-verify pk "" sg)))))

(deftest k-rfc8032-test2
  (let [pk (vs.core/rt-crypto-ed25519-public-key SEED2)
        sg (vs.core/rt-crypto-ed25519-sign SEED2 MSG2)]
    (is (= PUB2 (hex pk)))
    (is (= SIG2 (hex sg)))
    (is (true? (vs.core/rt-crypto-ed25519-verify pk MSG2 sg)))
    (is (false? (vs.core/rt-crypto-ed25519-verify pk "" sg)) "another message")
    (is (false? (vs.core/rt-crypto-ed25519-verify (vs.core/rt-crypto-ed25519-public-key SEED1) MSG2 sg)) "another key")
    (is (false? (vs.core/rt-crypto-ed25519-verify pk MSG2 (binary 1 2 3))) "a signature that is not 64 bytes")
    (is (false? (vs.core/rt-crypto-ed25519-verify (binary 1 2 3) MSG2 sg)) "a key that is not 32 bytes")))

(deftest k-sha512-vectors
  (is (= (str "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd4741"
              "7a81a538327af927da3e")
         (hex (vs.core/rt-crypto-sha512 ""))) "FIPS 180-2: the empty message")
  (is (= (str "8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd"
              "26545e96e55b874be909")
         (hex (vs.core/rt-crypto-sha512 (str "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopq"
                                             "klmnopqrlmnopqrsmnopqrstnopqrstu"))))
      "FIPS 180-2: the 896-bit message, two blocks"))

;; RFC 8032 TEST 1's signature altered: one bit of R flipped, one bit of S flipped, and S + L (a non-canonical S that a
;; verifier skipping RFC 8032 §5.1.7's `S < L` check accepts, since [S + L]B = [S]B)
(def SIG1-FLIP-R (bin "5FZDAMNgrHKQhuLMgG6CioSHfx645dl02HPgZSJJAVVfuIIVkKM7rMYeOXAc+bRr0lv18FlbviRlUUFDjnoQCw=="))
(def SIG1-FLIP-S (bin "5VZDAMNgrHKQhuLMgG6CioSHfx645dl02HPgZSJJAVVfuIIVkKM7rMceOXAc+bRr0lv18FlbviRlUUFDjnoQCw=="))
(def SIG1-S+L (bin "5VZDAMNgrHKQhuLMgG6CioSHfx645dl02HPgZSJJAVVMjHhyqgZOBJ27MBP78pOA0lv18FlbviRlUUFDjnoQGw=="))

(deftest k-verify-rejects
  (let [pk1 (vs.core/rt-crypto-ed25519-public-key SEED1)
        pk2 (vs.core/rt-crypto-ed25519-public-key SEED2)
        sg2 (vs.core/rt-crypto-ed25519-sign SEED2 MSG2)]
    (is (= SIG1 (hex (bin "5VZDAMNgrHKQhuLMgG6CioSHfx645dl02HPgZSJJAVVfuIIVkKM7rMYeOXAc+bRr0lv18FlbviRlUUFDjnoQCw==")))
        "the altered signatures start from TEST 1's")
    (is (false? (vs.core/rt-crypto-ed25519-verify pk2 (binary 0x73) sg2)) "the message's low bit flipped")
    (is (false? (vs.core/rt-crypto-ed25519-verify pk1 "" SIG1-FLIP-R)) "a bit of R flipped")
    (is (false? (vs.core/rt-crypto-ed25519-verify pk1 "" SIG1-FLIP-S)) "a bit of S flipped")
    (is (false? (vs.core/rt-crypto-ed25519-verify pk1 "" SIG1-S+L)) "S >= L: non-canonical")))

(deftest k-group-rows
  (is (= (hex B) (hex (vs.core/rt-crypto-ed25519-scalarmult ONE B))) "[1]B = B")
  (is (= (hex (vs.core/rt-crypto-ed25519-scalarmult TWO B)) (hex (vs.core/rt-crypto-ed25519-mul-add ONE B ONE B)))
      "[2]B = [1]B + [1]B")
  (is (= (hex ONE) (hex (vs.core/rt-crypto-ed25519-scalarmult L B))) "[L]B is the identity")
  (is (nil? (vs.core/rt-crypto-ed25519-scalarmult ONE TWO)) "y = 2 is no point")
  (is (nil? (vs.core/rt-crypto-ed25519-mul-add ONE B ONE TWO)) "either point refused"))

(deftest k-map-to-point
  (let [u0 (bin "ncAiI9pCY4QmigtImyiwCEZAmUkZZ/bwWXhT6TmVPqA=")
        u1 (bin "u4IDDbwryroyqQvy4geoSoVvxfAzt3xICDarb3f0Dxk=")
        m (vs.core/rt-crypto-ed25519-map-to-point u0 u1)]
    (is (= 32 (count m)))
    (is (= (hex m) (hex (vs.core/rt-crypto-ed25519-map-to-point u0 u1))) "deterministic")
    (is (= (hex ONE) (hex (vs.core/rt-crypto-ed25519-scalarmult L m))) "in the prime-order subgroup")))
