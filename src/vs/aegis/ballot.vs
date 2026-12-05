(ns vs.aegis.ballot
  "vs.aegis.ballot — the VS face of eve.aegis.ballot (aegis's ballot; eve apps/aegis, vendored under vendor/eve): every public
   name of eve's namespace, eve's implementation. A program names this namespace — an eve.* namespace resolves only
   for a requirer inside VS's own trees (compose.vs eve-internal-requirer?; INSPECT-SIMULATOR-PLAN §6: \"put the code
   in a vs.* face\"), and atom.broker's aegis chat and broker are programs."
  (:refer-clojure :exclude [scope-info make-issuer request-ballot sign-statement count-statement verify-statement request-message new-ballot finish-ballot spend nullifier verify-ballot over-issued?])
  (:require [eve.aegis.ballot :as e]))

(def scope-info e/scope-info)
(def make-issuer e/make-issuer)
(def request-ballot e/request-ballot)
(def sign-statement e/sign-statement)
(def count-statement e/count-statement)
(def verify-statement e/verify-statement)
(def request-message e/request-message)
(def new-ballot e/new-ballot)
(def finish-ballot e/finish-ballot)
(def spend e/spend)
(def nullifier e/nullifier)
(def verify-ballot e/verify-ballot)
(def over-issued? e/over-issued?)
