;; gaps: TL-03 · constraints: L16/C7
(ns crypto-aead-kat-test
  "L16 C7 (TL-03) — the AEAD module answers NIST vectors from a `.vs` program, and refuses a forged tag. The module is
   kernel/wasm/aead_module.vs (sha256.vs + aes.vs + gcm.vs + hkdf.vs): AES-256-GCM, NIST SP 800-38D, 96-bit IV, the full
   128-bit tag, additional authenticated data of any length — read from gcm.vs's own header, so the vectors are GCM's:
   test cases 13-16 of the GCM spec submitted with SP 800-38D (K, IV, P, A, C, T below, hex; provenance and the OpenSSL
   cross-check in test/aegis/fixtures/vectors/gcm_13_16.json).

   THE API THIS FILE PINS (vs.crypto, src/vs/crypto.vs; the rows are program_runtime.vs's rt-crypto-aead-seal / -open, which
   call the kernel's aes_gcm_* — gcm.vs is spliced into kernel.vs by the same unit):
     (aead-seal key iv aad bytes)   key 32 bytes, iv 12 bytes, aad any bytes -> ciphertext ‖ tag (16 bytes), the sealed
                                    layout WebCrypto's AES-GCM returns
     (aead-open key iv aad sealed)  -> the plaintext bytes; throws ex-info {:reason :aead/auth-failed} when the tag does not
                                    verify (a wrong key; an altered ciphertext, iv, tag or aad; a sealed input shorter
                                    than the tag) — no plaintext out
   The same contract is held by aegis.kernel-aead (test/aegis/kernel_aead_test.vs), whose vectors
   these are. The same vectors run on the bare kernel.wasm in vs/test/test-ledger/kernel_direct_crypto.py (tl-03f). Lives in vs/test-xfail/tests-and-ledgers/ until a builder carries the rows (the chain's cut), then moves to vs/test/vs/."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.crypto :as crypto]))

;; [case K IV P A C T], hex — the same four cases as test/aegis/kernel_aead_test.vs GCM-VECTORS
(def ^:private gcm-vectors
  [[13 "0000000000000000000000000000000000000000000000000000000000000000" "000000000000000000000000"
    "" "" "" "530f8afbc74536b9a963b4f1c4cb738b"]
   [14 "0000000000000000000000000000000000000000000000000000000000000000" "000000000000000000000000"
    "00000000000000000000000000000000" ""
    "cea7403d4d606b6e074ec5d3baf39d18" "d0d1c8a799996bf0265b98b5d48ab919"]
   [15 "feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308" "cafebabefacedbaddecaf888"
    "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255"
    ""
    "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662898015ad"
    "b094dac5d93471bdec1a502270e3cc6c"]
   [16 "feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308" "cafebabefacedbaddecaf888"
    "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39"
    "feedfacedeadbeeffeedfacedeadbeefabaddad2"
    "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662"
    "76fc6ece0f4e1768cddf8853bb2d551b"]])

(defn- hx [h] (crypto/hex->bytes h))
(defn- hex [b] (crypto/bytes->hex b))

(defn- flip-hex
  "the hex string h with the low bit of byte i flipped"
  [h i]
  (let [b (crypto/hex->bytes h)
        v (vec (map (fn [j] (.charCodeAt b j)) (range (count b))))]
    (hex (assoc v i (bit-xor (nth v i) 1)))))

(defn- thrown-reason [f]
  (try (f) nil (catch :default e (:reason (ex-data e)))))

(deftest aead-gcm-test-cases-13-16
  (testing "seal reproduces C ‖ T, open returns P"
    (doseq [[n k iv p a c t] gcm-vectors]
      (is (= (str c t) (hex (crypto/aead-seal (hx k) (hx iv) (hx a) (hx p)))) (str "case " n " seal"))
      (is (= p (hex (crypto/aead-open (hx k) (hx iv) (hx a) (hx (str c t))))) (str "case " n " open")))))

(deftest aead-tamper-fails
  (let [[n k iv p a c t] (nth gcm-vectors 3)
        sealed (str c t)
        open (fn [key iv' aad s] (crypto/aead-open (hx key) (hx iv') (hx aad) (hx s)))]
    (testing "the untampered case 16 opens (control)"
      (is (= p (hex (open k iv a sealed)))))
    (testing "a flipped tag byte"
      (is (= :aead/auth-failed (thrown-reason #(open k iv a (flip-hex sealed (- (/ (count sealed) 2) 1)))))))
    (testing "a flipped ciphertext byte"
      (is (= :aead/auth-failed (thrown-reason #(open k iv a (flip-hex sealed 3))))))
    (testing "a flipped aad byte"
      (is (= :aead/auth-failed (thrown-reason #(open k iv (flip-hex a 2) sealed)))))
    (testing "a flipped iv byte"
      (is (= :aead/auth-failed (thrown-reason #(open k (flip-hex iv 0) a sealed)))))
    (testing "a wrong key"
      (is (= :aead/auth-failed (thrown-reason #(open (flip-hex k 0) iv a sealed)))))
    (testing "a sealed input shorter than the tag"
      (is (= :aead/auth-failed (thrown-reason #(open k iv a "00ff")))))))

(deftest aead-refuses-bad-sizes
  (let [[n k iv p a c t] (nth gcm-vectors 3)]
    (is (thrown? Exception (crypto/aead-seal (hx (subs k 2)) (hx iv) (hx a) (hx p))) "a 31-byte key")
    (is (thrown? Exception (crypto/aead-seal (hx k) (hx (subs iv 2)) (hx a) (hx p))) "an 11-byte iv")))
