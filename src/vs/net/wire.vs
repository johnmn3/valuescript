(ns vs.net.wire
  "vs.net.wire — the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L8): eve.net.wire's every public name
   (eve's implementation, eve.net's byte vectors), and the names the old VS namespace (vs.base.net.wire, base) offered that eve's do not
   take. A name both define is eve's here; a caller of the old meaning (a byte string) stays on the base until U1b moves it
   onto the binary. A program names this namespace."
  (:refer-clojure :exclude [CREATE-MAX-ATTEMPTS CREATE-BACKOFF-BASE-MS CREATE-BACKOFF-CAP-MS create deref-atom cas-root release-reader renew-lease PRESIGN-BATCH presign base64-encode base64-decode blobToBase64 base64ToBlob parse-skeleton build-skeleton parseSkeleton buildSkeleton create-atom PRESIGN-TTL presigner reset-presign-cache! createAtom derefAtom casRoot releaseReader])
  (:require [eve.net.wire :as e]
            [vs.base.net.wire :as b0]))

;; eve.net.wire
(def CREATE-MAX-ATTEMPTS e/CREATE-MAX-ATTEMPTS)
(def CREATE-BACKOFF-BASE-MS e/CREATE-BACKOFF-BASE-MS)
(def CREATE-BACKOFF-CAP-MS e/CREATE-BACKOFF-CAP-MS)
(def create e/create)
(def deref-atom e/deref-atom)
(def cas-root e/cas-root)
(def release-reader e/release-reader)
(def renew-lease e/renew-lease)
(def PRESIGN-BATCH e/PRESIGN-BATCH)
(def presign e/presign)

;; what the old net.wire offered (its names that eve's do not take), through vs.base.net.wire
(def base64-encode b0/base64-encode)
(def base64-decode b0/base64-decode)
(def blobToBase64 b0/blobToBase64)
(def base64ToBlob b0/base64ToBlob)
(def parse-skeleton b0/parse-skeleton)
(def build-skeleton b0/build-skeleton)
(def parseSkeleton b0/parseSkeleton)
(def buildSkeleton b0/buildSkeleton)
(def create-atom b0/create-atom)
(def PRESIGN-TTL b0/PRESIGN-TTL)
(def presigner b0/presigner)
(def reset-presign-cache! b0/reset-presign-cache!)
(def createAtom b0/createAtom)
(def derefAtom b0/derefAtom)
(def casRoot b0/casRoot)
(def releaseReader b0/releaseReader)
