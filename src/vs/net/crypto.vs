(ns vs.net.crypto
  "vs.net.crypto — the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L8): eve.net.crypto's every public name
   (eve's implementation, eve.net's bytes: eve.bin binaries since eve's U2, 2026-12-09), and the names the old VS namespace (vs.base.net.crypto, base) offered that eve's do not
   take. A name both define is eve's here; a caller of the old meaning (a byte string) stays on the base until U1b moves it
   onto the binary. A program names this namespace."
  (:refer-clojure :exclude [hmac-sha256 hkdf-sha256 derive-block-key blob-iv crypt-blob encrypt-blob decrypt-blob aes256-encrypt-block aes256-ctr ctx-block-key])
  (:require [eve.net.crypto :as e]
            [vs.base.net.crypto :as b0]))

;; eve.net.crypto
(def hmac-sha256 e/hmac-sha256)
(def hkdf-sha256 e/hkdf-sha256)
(def derive-block-key e/derive-block-key)
(def blob-iv e/blob-iv)
(def crypt-blob e/crypt-blob)
(def encrypt-blob e/encrypt-blob)
(def decrypt-blob e/decrypt-blob)

;; what the old net.crypto offered (its names that eve's do not take), through vs.base.net.crypto
(def aes256-encrypt-block b0/aes256-encrypt-block)
(def aes256-ctr b0/aes256-ctr)
(def ctx-block-key b0/ctx-block-key)
