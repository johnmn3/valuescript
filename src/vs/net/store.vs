(ns vs.net.store
  "vs.net.store — the store role: blobs behind presigned URLs (an S3-compatible store's part, eve's HMAC presign). A face: eve.net.store's own implementation, its public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN
   U1, the vs.net row). A program names this namespace, never eve.net.store."
  (:require [eve.net.store :as e]))

(def modes e/modes)
(def handle e/handle)
(def store e/store)
(def stats e/stats)
