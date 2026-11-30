(ns vs.crypto
  "vs.crypto — cryptography, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L7):
     eve.crypto's — hmac-sha256, sha384, sha512, xxh3-128, random-bytes, ed25519 (keys, sign, verify, scalarmult,
     mul-add, map-to-point), x25519, aes256-ctr, aes256-gcm-seal / -open, modpow / modmul / modinv — the same on every eve
     host;
     and what vs.crypto offered — the kernel's own SHA-256, AES-256-CTR and AES-256-GCM (sha256, sha256-hex, aes-ctr,
     aead-seal, aead-open), hex, byte-string — served by vs.base.crypto.
   sha256 takes the binary (the core's B1; the kernel row reads it in place and answers a binary — U1b) or a byte string
   through the base, and eve's byte vector through eve.crypto: one name, each representation to its implementation.
   A program names vs.crypto, never eve.crypto or vs.base.crypto."
  (:refer-clojure :exclude [])
  (:require [vs.base.crypto :as b]
            [eve.crypto :as e]))

;; eve.crypto
(def hmac-sha256 e/hmac-sha256)
(def aes256-ctr e/aes256-ctr)
(def xxh3-128 e/xxh3-128)
(def random-bytes e/random-bytes)
(def ed25519-public-key e/ed25519-public-key)
(def ed25519-sign e/ed25519-sign)
(def ed25519-verify e/ed25519-verify)
(def sha384 e/sha384)
(def sha512 e/sha512)
(def modpow e/modpow)
(def modmul e/modmul)
(def modinv e/modinv)
(def ed25519-scalarmult e/ed25519-scalarmult)
(def ed25519-mul-add e/ed25519-mul-add)
(def x25519 e/x25519)
(def aes256-gcm-seal e/aes256-gcm-seal)
(def aes256-gcm-open e/aes256-gcm-open)
(def ed25519-map-to-point e/ed25519-map-to-point)

;; sha256: one name over every representation
(defn sha256 "the SHA-256 digest: a binary for a binary, a byte string for a byte string (the kernel's row), eve's byte
  vector for a byte vector (eve.crypto)" [x] (if (vector? x) (e/sha256 x) (b/sha256 x)))

;; what vs.crypto offered, through the base
(defn byte-string [x] (b/byte-string x))
(defn bytes->hex [x] (b/bytes->hex x))
(defn hex->bytes [h] (b/hex->bytes h))
(defn sha256-hex [x] (b/sha256-hex x))
(defn aes-ctr [key iv x] (b/aes-ctr key iv x))
(defn aead-seal [key iv aad x] (b/aead-seal key iv aad x))
(defn aead-open [key iv aad sealed] (b/aead-open key iv aad sealed))
