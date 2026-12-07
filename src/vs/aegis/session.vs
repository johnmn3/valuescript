(ns vs.aegis.session
  "vs.aegis.session — the VS face of eve.aegis.session (aegis's session; eve apps/aegis, vendored under vendor/eve): every public
   name of eve's namespace, eve's implementation. A program names this namespace — an eve.* namespace resolves only
   for a requirer inside VS's own trees (compose.vs eve-internal-requirer?; INSPECT-SIMULATOR-PLAN §6: \"put the code
   in a vs.* face\"), and atom.broker's aegis chat and broker are programs."
  (:refer-clojure :exclude [session-keypair register valid-session?])
  (:require [eve.aegis.session :as e]))

(def session-keypair e/session-keypair)
(def register e/register)
(def valid-session? e/valid-session?)
