(ns vs.aegis.regions
  "vs.aegis.regions — the VS face of eve.aegis.regions (aegis's regions; eve apps/aegis, vendored under vendor/eve): every public
   name of eve's namespace, eve's implementation. A program names this namespace — an eve.* namespace resolves only
   for a requirer inside VS's own trees (compose.vs eve-internal-requirer?; INSPECT-SIMULATOR-PLAN §6: \"put the code
   in a vs.* face\"), and atom.broker's aegis chat and broker are programs."
  (:refer-clojure :exclude [x25519-secret x25519-public key-commit seal-box open-box new-lockbox rotate-lockbox extend-lockbox open-key key-at seal-content open-content seal-blob open-blob wrap-dek unwrap-dek regions region-named reader-group history-mode recipients lockbox-root lockbox-shape-refusal lockbox-refusal write-refusal])
  (:require [eve.aegis.regions :as e]))

(def x25519-secret e/x25519-secret)
(def x25519-public e/x25519-public)
(def key-commit e/key-commit)
(def seal-box e/seal-box)
(def open-box e/open-box)
(def new-lockbox e/new-lockbox)
(def rotate-lockbox e/rotate-lockbox)
(def extend-lockbox e/extend-lockbox)
(def open-key e/open-key)
(def key-at e/key-at)
(def seal-content e/seal-content)
(def open-content e/open-content)
(def seal-blob e/seal-blob)
(def open-blob e/open-blob)
(def wrap-dek e/wrap-dek)
(def unwrap-dek e/unwrap-dek)
(def regions e/regions)
(def region-named e/region-named)
(def reader-group e/reader-group)
(def history-mode e/history-mode)
(def recipients e/recipients)
(def lockbox-root e/lockbox-root)
(def lockbox-shape-refusal e/lockbox-shape-refusal)
(def lockbox-refusal e/lockbox-refusal)
(def write-refusal e/write-refusal)
