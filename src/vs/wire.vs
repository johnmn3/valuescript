(ns vs.wire
  "vs.wire — eve's eve.wire, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.wire under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.wire."
  (:refer-clojure :exclude [set-codec! encode decode data? encodable?])
  (:require [eve.wire :as e]))

(def set-codec! e/set-codec!)
(def encode e/encode)
(def decode e/decode)
(def data? e/data?)
(def encodable? e/encodable?)

