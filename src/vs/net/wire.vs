(ns vs.net.wire
  "vs.net.wire — the client's side of the broker's wire (WIRE.md §2–§3): create, deref, cas-root, release-reader, renew-lease, presign. A face: eve.net.wire's own implementation, its public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN
   U1, the vs.net row). A program names this namespace, never eve.net.wire."
  (:require [eve.net.wire :as e]))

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
