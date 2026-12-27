(ns k6-javax-crypto-test
  "K6: javax.crypto's Cipher (AES, CBC and ECB, PKCS5Padding and NoPadding), Mac (HmacSHA256), SecretKeySpec and
   IvParameterSpec, checked against FIPS-197 C.1/C.3, SP 800-38A F.2.1 and RFC 4231 case 2. MEASURED before
   (2026-12-17, usermanager run 28 on cohost.core, natively): ring.middleware.session.cookie's load stopped at
   `RUN-TRIP form 2139 javax.crypto.Cipher/getInstance` — no class file served javax.crypto."
  (:require [clojure.test :refer [deftest is]])
  (:import [javax.crypto Cipher Mac]
           [javax.crypto.spec SecretKeySpec IvParameterSpec]))

(defn- hex->ba [h]
  (byte-array (map (fn [k] (let [b (Integer/parseInt (subs h (* 2 k) (+ 2 (* 2 k))) 16)] (if (> b 127) (- b 256) b)))
                   (range (quot (count h) 2)))))

(defn- ba->hex [b]
  (apply str (map (fn [x] (let [s (Integer/toHexString (bit-and x 255))] (if (= 1 (count s)) (str "0" s) s))) (vec b))))

(deftest aes-block-vectors
  (let [c (Cipher/getInstance "AES/ECB/NoPadding")]
    (.init c Cipher/ENCRYPT_MODE (SecretKeySpec. (hex->ba "000102030405060708090a0b0c0d0e0f") "AES"))
    (is (= "69c4e0d86a7b0430d8cdb78070b4c55a" (ba->hex (.doFinal c (hex->ba "00112233445566778899aabbccddeeff"))))))
  (let [c (Cipher/getInstance "AES/ECB/NoPadding")
        k (SecretKeySpec. (hex->ba "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f") "AES")]
    (.init c Cipher/ENCRYPT_MODE k)
    (is (= "8ea2b7ca516745bfeafc49904b496089" (ba->hex (.doFinal c (hex->ba "00112233445566778899aabbccddeeff")))))
    (.init c Cipher/DECRYPT_MODE k)
    (is (= "00112233445566778899aabbccddeeff" (ba->hex (.doFinal c (hex->ba "8ea2b7ca516745bfeafc49904b496089")))))))

(deftest aes-cbc-vector
  (let [c (Cipher/getInstance "AES/CBC/NoPadding")
        k (SecretKeySpec. (hex->ba "2b7e151628aed2a6abf7158809cf4f3c") "AES")
        iv (IvParameterSpec. (hex->ba "000102030405060708090a0b0c0d0e0f"))]
    (.init c Cipher/ENCRYPT_MODE k iv)
    (is (= "7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2"
           (ba->hex (.doFinal c (hex->ba "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51")))))))

(deftest aes-cbc-pkcs5-round-trip
  (let [k (SecretKeySpec. (hex->ba "2b7e151628aed2a6abf7158809cf4f3c") "AES")
        iv (IvParameterSpec. (hex->ba "000102030405060708090a0b0c0d0e0f"))
        e (doto (Cipher/getInstance "AES/CBC/PKCS5Padding") (.init Cipher/ENCRYPT_MODE k iv))
        ct (.doFinal e (.getBytes "{:flash \"saved\"}"))
        d (doto (Cipher/getInstance "AES/CBC/PKCS5Padding") (.init Cipher/DECRYPT_MODE k iv))]
    (is (= 16 (.getBlockSize e)))
    (is (= 32 (alength ct)))
    (is (= "{:flash \"saved\"}" (String. (.doFinal d ct))))
    (is (thrown? Exception (Cipher/getInstance "DES/CBC/PKCS5Padding")))))

(deftest hmac-sha256-vector
  (let [m (Mac/getInstance "HmacSHA256")]
    (.init m (SecretKeySpec. (.getBytes "Jefe") "HmacSHA256"))
    (is (= "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
           (ba->hex (.doFinal m (.getBytes "what do ya want for nothing?")))))
    (is (= 32 (.getMacLength m)))))
