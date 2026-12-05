(ns vs.aegis.commit
  "vs.aegis.commit — the VS face of eve.aegis.commit (aegis's commit; eve apps/aegis, vendored under vendor/eve): every public
   name of eve's namespace, eve's implementation. A program names this namespace — an eve.* namespace resolves only
   for a requirer inside VS's own trees (compose.vs eve-internal-requirer?; INSPECT-SIMULATOR-PLAN §6: \"put the code
   in a vs.* face\"), and atom.broker's aegis chat and broker are programs."
  (:refer-clojure :exclude [hkdf-sha256 room-key commitment seal open])
  (:require [eve.aegis.commit :as e]))

(def hkdf-sha256 e/hkdf-sha256)
(def room-key e/room-key)
(def commitment e/commitment)
(def seal e/seal)
(def open e/open)
