(ns vs.aegis.clsag
  "vs.aegis.clsag — the VS face of eve.aegis.clsag (aegis's clsag; eve apps/aegis, vendored under vendor/eve): every public
   name of eve's namespace, eve's implementation. A program names this namespace — an eve.* namespace resolves only
   for a requirer inside VS's own trees (compose.vs eve-internal-requirer?; INSPECT-SIMULATOR-PLAN §6: \"put the code
   in a vs.* face\"), and atom.broker's aegis chat and broker are programs."
  (:refer-clojure :exclude [SCOPE-DST sc-mul sc-add sc-sub hash-scalar random-scalar IDENTITY BASE base-computed scope-point secret-scalar key-image sign verify])
  (:require [eve.aegis.clsag :as e]))

(def SCOPE-DST e/SCOPE-DST)
(def sc-mul e/sc-mul)
(def sc-add e/sc-add)
(def sc-sub e/sc-sub)
(def hash-scalar e/hash-scalar)
(def random-scalar e/random-scalar)
(def IDENTITY e/IDENTITY)
(def BASE e/BASE)
(def base-computed e/base-computed)
(def scope-point e/scope-point)
(def secret-scalar e/secret-scalar)
(def key-image e/key-image)
(def sign e/sign)
(def verify e/verify)
