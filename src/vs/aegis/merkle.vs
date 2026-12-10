(ns vs.aegis.merkle
  "vs.aegis.merkle — the VS face of eve.aegis.merkle (aegis's merkle; eve apps/aegis, vendored under vendor/eve): every public
   name of eve's namespace, eve's implementation. A program names this namespace — an eve.* namespace resolves only
   for a requirer inside VS's own trees (compose.vs eve-internal-requirer?; INSPECT-SIMULATOR-PLAN §6: \"put the code
   in a vs.* face\"), and atom.broker's aegis chat and broker are programs."
  (:refer-clojure :exclude [compare-bytes byte-ints bytes32? key-bytes chain field-of record-get record-leaf sidecar-leaf sidecar-root membership-opening verify-membership non-membership-opening verify-non-membership key-assoc-witness verify-key-assoc key-dissoc-witness verify-key-dissoc])
  (:require [eve.aegis.merkle :as e]))

(def compare-bytes e/compare-bytes)
(def byte-ints e/byte-ints)
(def bytes32? e/bytes32?)
(def key-bytes e/key-bytes)
(def chain e/chain)
(def field-of e/field-of)
(def record-get e/record-get)
(def record-leaf e/record-leaf)
(def sidecar-leaf e/sidecar-leaf)
(def sidecar-root e/sidecar-root)
(def membership-opening e/membership-opening)
(def verify-membership e/verify-membership)
(def non-membership-opening e/non-membership-opening)
(def verify-non-membership e/verify-non-membership)
(def key-assoc-witness e/key-assoc-witness)
(def verify-key-assoc e/verify-key-assoc)
(def key-dissoc-witness e/key-dissoc-witness)
(def verify-key-dissoc e/verify-key-dissoc)
