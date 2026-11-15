;; gaps: TL-03 · constraints: L16/C6 L16/C7
(ns crypto-kat-test
  "L16 C6 + C7 (TL-03) — the kernel's own SHA-256 and AES-256-CTR answer their published vectors from a `.vs` program.
   `vs.crypto` reaches the kernel's sha256.vs / aes.vs through the `program_runtime.vs` rows `rt-crypto-sha256` and
   `rt-crypto-aes-ctr`; the contracts are the standards':
     FIPS 180-4  SHA-256 example messages: \"abc\", \"\", the 448-bit and the 896-bit messages (1,000,000 x \"a\" is
     crypto_kat_million_a_test.vs: a program has no collector, and its 1 MB message and byte array are 3 MB of garbage
     the other vectors should not share a heap with)
     NIST SP 800-38A F.5.5  CTR-AES256 encrypt and decrypt, four blocks (and a length that is not a block multiple)
   and `vs.crypto/sha256-hex` agrees with `vs.ir/ir-sha-hex`, the separate native hasher, over 100 pseudo-random inputs
   (a wrong-but-deterministic digest would pass every round trip and corrupt every CID; two hashers that agree on
   the vectors and on 100 random messages cannot both be wrong the same way).
   The same vectors are checked on the bare kernel by vs/test/test-ledger/kernel_direct_crypto.py (tl-03f), which passes on
   the committed kernel.wasm today; THIS file needs a builder that carries the rows. The authenticated mode, AES-GCM
   (NIST test cases 13-16 and tamper rejection), is crypto_aead_kat_test.vs.
   Lives in vs/test-xfail/tests-and-ledgers/ until it is green on a builder with the rows, then moves to vs/test/vs/."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.crypto :as crypto]
            [vs.ir :as ir]))

(def ^:private abc-448 "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
(def ^:private abc-896 "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu")

(deftest sha256-fips-abc
  (is (= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" (crypto/sha256-hex (.getBytes "abc")))))

(deftest sha256-fips-empty
  (is (= "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" (crypto/sha256-hex (.getBytes ""))))
  (is (= 32 (.-length (crypto/sha256 ""))) "the raw digest is 32 bytes"))

(deftest sha256-fips-448-bit
  (is (= "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1" (crypto/sha256-hex (.getBytes abc-448)))))

(deftest sha256-fips-896-bit
  (is (= "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1" (crypto/sha256-hex (.getBytes abc-896)))))

(deftest sha256-input-forms
  (testing "a string, a byte array, a vector and a seq of the same bytes digest alike"
    (let [want "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"]
      (is (= want (crypto/sha256-hex "abc")))
      (is (= want (crypto/sha256-hex (.getBytes "abc"))))
      (is (= want (crypto/sha256-hex [97 98 99])))
      (is (= want (crypto/sha256-hex (list 97 98 99))))))
  (testing "a bad byte is refused, not wrapped"
    (is (thrown? Exception (crypto/sha256-hex [97 256])))
    (is (thrown? Exception (crypto/sha256-hex [97 "b"])))
    (is (thrown? Exception (crypto/sha256-hex nil)))))

(defn- lcg-bytes
  "n deterministic pseudo-random bytes from a seed (the test-ledger's own LCG, tl_fixtures.vs): a vector of 0..255"
  [seed n]
  (loop [s seed i 0 acc []]
    (if (>= i n)
      acc
      (let [s2 (mod (+ (* 1103515245 s) 12345) 2147483648)]
        (recur s2 (inc i) (conj acc (bit-and (quot s2 65536) 255)))))))

(deftest sha256-agrees-with-ir
  (testing "100 pseudo-random inputs of 0..299 bytes: the kernel's SHA-256 and vs.ir's agree"
    (doseq [i (range 100)]
      (let [bs (lcg-bytes (+ 1 i) (rem (* i 37) 300))
            s (crypto/byte-string bs)]
        (is (= (ir/ir-sha-hex s) (crypto/sha256-hex bs)) (str "input " i " (" (count bs) " bytes)"))))))

;; ── AES-256-CTR, NIST SP 800-38A F.5.5 ──────────────────────────────

(def ^:private ctr-key "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
(def ^:private ctr-iv "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
(def ^:private ctr-pt
  (str "6bc1bee22e409f96e93d7e117393172a" "ae2d8a571e03ac9c9eb76fac45af8e51"
       "30c81c46a35ce411e5fbc1191a0a52ef" "f69f2445df4f9b17ad2b417be66c3710"))
(def ^:private ctr-ct
  (str "601ec313775789a5b7a7f504bbf3d228" "f443e3ca4d62b59aca84e990cacaf5c5"
       "2b0930daa23de94ce87017ba2d84988d" "dfc9c58db67aada613c2dd08457941a6"))

(deftest aes256-ctr-sp800-38a
  (let [k (crypto/hex->bytes ctr-key) v (crypto/hex->bytes ctr-iv)]
    (testing "F.5.5 CTR-AES256.Encrypt"
      (is (= ctr-ct (crypto/bytes->hex (crypto/aes-ctr k v (crypto/hex->bytes ctr-pt))))))
    (testing "F.5.5 CTR-AES256.Decrypt (CTR is its own inverse)"
      (is (= ctr-pt (crypto/bytes->hex (crypto/aes-ctr k v (crypto/hex->bytes ctr-ct))))))
    (testing "a length that is not a block multiple is the keystream's truncation"
      (is (= (subs ctr-ct 0 74) (crypto/bytes->hex (crypto/aes-ctr k v (crypto/hex->bytes (subs ctr-pt 0 74)))))
          "37 bytes"))
    (testing "the empty message"
      (is (= "" (crypto/aes-ctr k v ""))))
    (testing "the iv and the key are left alone: the same call answers the same bytes"
      (is (= (crypto/aes-ctr k v "hello") (crypto/aes-ctr k v "hello"))))
    (testing "byte vectors are accepted for the key, the iv and the data"
      (let [bv (fn [h] (let [b (crypto/hex->bytes h)] (vec (map (fn [i] (.charCodeAt b i)) (range (quot (count h) 2))))))]
        (is (= ctr-ct (crypto/bytes->hex (crypto/aes-ctr (bv ctr-key) (bv ctr-iv) (bv ctr-pt)))))))))

(deftest aes256-ctr-refuses-bad-sizes
  (let [k (crypto/hex->bytes ctr-key) v (crypto/hex->bytes ctr-iv)]
    (is (thrown? Exception (crypto/aes-ctr (.substring k 0 31) v "x")) "a 31-byte key")
    (is (thrown? Exception (crypto/aes-ctr k (.substring v 0 15) "x")) "a 15-byte iv")
    (is (thrown? Exception (crypto/aes-ctr k (str v "x") "x")) "a 17-byte iv")))
