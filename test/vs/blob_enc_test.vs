(ns blob-enc-test
  "L14 C8 (G11) — blob encryption uses a per-block HKDF key, byte-identical to VSv1's crypto.js / the kernel's enc.vs and
   aes.vs. The primitives are held to their standards (FIPS-197 C.3, NIST SP 800-38A F.5.5, RFC 5869 A.1, RFC 4231 TC1);
   the blob functions to the contract: two blocks of identical plaintext encrypt to different ciphertexts, each decrypts to
   the plaintext, a flipped ciphertext byte fails authentication (the plaintext's SHA-256, the blob's address, no longer
   matches). VSv1: src/vs/eve/crypto.js encryptBlob / decryptBlob / deriveBlockKey @ 1b37d45e."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.net.crypto :as bc]
            [vs.net.blobs :as b]
            [vs.base.bin :as bytes]   ; the binary (U1b: the blob functions answer binaries)
            [vs.net.blobs :as walk]
            [vs.net.s3-sign :as s3]))

(defn- hex [v] (s3/bytesToHex v))
(defn- unhex [s] (s3/hexToBytes s))

(deftest aes256-fips197
  (is (= "8ea2b7ca516745bfeafc49904b496089"
         (hex (bc/aes256-encrypt-block (vec (range 32)) (unhex "00112233445566778899aabbccddeeff"))))))

(deftest aes256-ctr-sp800-38a
  (let [key (unhex "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
        iv (unhex "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
        pt (unhex (str "6bc1bee22e409f96e93d7e117393172a" "ae2d8a571e03ac9c9eb76fac45af8e51"))]
    (is (= (str "601ec313775789a5b7a7f504bbf3d228" "f443e3ca4d62b59aca84e990cacaf5c5")
           (hex (bc/aes256-ctr key iv pt))))
    (is (= pt (bc/aes256-ctr key iv (bc/aes256-ctr key iv pt))) "decrypting is the same transform")
    (is (= 5 (count (bc/aes256-ctr key iv [1 2 3 4 5]))) "a partial last block is cut, not padded")))

(deftest hmac-and-hkdf-standards
  (is (= "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"
         (hex (bc/hmac-sha256 (vec (repeat 20 11)) (vec (map (fn [c] (.charCodeAt "Hi There" c)) (range 8)))))))
  (is (= "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"
         (hex (bc/hkdf-sha256 (vec (repeat 22 11)) (unhex "000102030405060708090a0b0c")
                              (unhex "f0f1f2f3f4f5f6f7f8f9") 42)))))

(def gak (vec (range 100 132)))
(def nonce-a (vec (range 1 17)))
(def nonce-b (vec (range 17 33)))
(def plain (bytes/of-ints (map (fn [i] (mod (* i 7) 256)) (range 200))))

(deftest block-key-is-per-block
  (let [k1 (bc/derive-block-key gak nonce-a 5 9)
        k2 (bc/derive-block-key gak nonce-b 5 9)
        k3 (bc/derive-block-key gak nonce-a 6 9)
        k4 (bc/derive-block-key gak nonce-a 5 10)]
    (is (= 32 (count k1)))
    (is (= k1 (bc/derive-block-key gak nonce-a 5 9)) "deterministic")
    (is (= 4 (count (distinct [k1 k2 k3 k4]))) "nonce, page id and slot index each change the key")
    (is (nil? (bc/derive-block-key gak (vec (repeat 16 0)) 5 9)) "an all-zero nonce is a shredded block: no key")
    (is (= 16 (count (bc/blob-iv k1))))
    (is (= (subvec (unhex (s3/sha256Hex (vec k1))) 0 16) (bc/blob-iv k1)) "IV = sha256(key)[0..16)")))

(deftest blob-ciphertexts-differ
  (let [ctx-a {:gak gak :nonce nonce-a :page-id 3 :slot-idx 1}
        ctx-b {:gak gak :nonce nonce-b :page-id 3 :slot-idx 2}
        ca (bc/encrypt-blob ctx-a plain)
        cb (bc/encrypt-blob ctx-b plain)]
    (is (= (count plain) (count ca)))
    (is (not= ca plain) "the ciphertext is not the plaintext")
    (is (not= ca cb) "identical plaintext in two blocks encrypts to two ciphertexts")))

(deftest blob-decrypts
  (let [ctx {:gak gak :nonce nonce-a :page-id 3 :slot-idx 1}
        sha (b/sha256-hex plain)
        c (bc/encrypt-blob ctx plain)]
    (is (= plain (bc/decrypt-blob ctx c)))
    (is (= plain (bc/decrypt-blob ctx c sha)) "with the address, the check passes")
    (is (= plain (bc/decrypt-blob {"gak" gak "nonce" nonce-a "pageId" 3 "slotIdx" 1} c sha)) "the plain-object spelling reads too")
    (is (not= plain (bc/decrypt-blob {:gak gak :nonce nonce-b :page-id 3 :slot-idx 1} c)) "another block's key does not decrypt it")))

(deftest blob-tamper-fails
  (let [ctx {:gak gak :nonce nonce-a :page-id 3 :slot-idx 1}
        sha (b/sha256-hex plain)
        c (bc/encrypt-blob ctx plain)
        flipped (bytes/join [(bytes/slice c 0 100) (bytes/u8 (bit-xor 1 (bytes/at c 100))) (bytes/slice c 101 (count c))])]
    (is (not= c flipped))
    (is (thrown? Exception (bc/decrypt-blob ctx flipped sha)) "one flipped byte fails authentication")
    (is (thrown? Exception (bc/decrypt-blob {:gak gak :nonce (vec (repeat 16 0)) :page-id 3 :slot-idx 1} c)) "a shredded block has no key")))

(deftest fetch-blob-decrypts-and-checks
  (let [ctx {:gak gak :nonce nonce-a :page-id 3 :slot-idx 1}
        blob (walk/string-blob plain)          ;; a block's wire form: the kernel adopts nothing else (WIRE.md §7)
        sha (b/sha256-hex blob)
        stored (bc/encrypt-blob ctx blob)
        cfg {:presign (fn [mode shas] (into {} (map (fn [s] [s (str "https://store.example/bkt/" s "?sig")]) shas)))
             :fetch (fn [_ _] {:status 200 :headers {} :body (bytes/bin stored)})}]   ;; :as :bytes: the bytes
    (let [off (b/fetch-blob nil sha cfg ctx)]
      (is (= (bytes/hex blob) (bytes/hex (b/read-block-bytes nil off (bytes/len blob))))
          "fetched, decrypted, checked against its address, adopted"))
    (is (thrown? Exception (b/fetch-blob nil (b/sha256-hex (walk/string-blob "other")) cfg {:gak gak :nonce nonce-b :page-id 3 :slot-idx 1}))
        "the wrong block key recovers other bytes: refused by the address")))

(deftest blobenc-upload-ciphertext
  (let [ctx {:gak gak :nonce nonce-a :page-id 3 :slot-idx 1}
        sha (b/sha256-hex plain)
        objs (atom {})
        cfg {:presign (fn [mode shas] (into {} (map (fn [s] [s (str "https://store.example/bkt/" s "?sig")]) shas)))
             :fetch (fn [url init]
                      (if (= "HEAD" (:method init))
                        {:status 404 :headers {} :body ""}
                        (do (swap! objs assoc (last (clojure.string/split (first (clojure.string/split url #"\?")) #"/"))
                                   (bytes/bin (:body init)))   ;; a PUT's body is the binary, raw
                            {:status 200 :headers {} :body ""})))}]
    (b/upload-blob :enc3 cfg sha plain ctx)
    (let [stored (get (deref objs) sha)]
      (is (= (count plain) (count stored)))
      (is (not= plain stored) "the object store holds ciphertext, never the plaintext")
      (is (= plain (bc/decrypt-blob ctx stored sha)) "and the ciphertext decrypts to the blob"))))
