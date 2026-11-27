(ns vs.net.presign
  "vs.net.presign — eve's HMAC presigner and its check (a store and its broker share the secret). A face: eve.net.presign's own implementation, its public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN
   U1, the vs.net row). A program names this namespace, never eve.net.presign."
  (:require [eve.net.presign :as e]))

(def hmac-presigner e/hmac-presigner)
(def hmac-ok? e/hmac-ok?)
