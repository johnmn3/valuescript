(ns vs.uuid
  "vs.uuid — eve's eve.uuid, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.uuid under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.uuid."
  (:refer-clojure :exclude [from-string to-words from-longs most-significant-bits least-significant-bits random-uuid squuid squuid-time-millis])
  (:require [eve.uuid :as e]))

(def from-string e/from-string)
(def to-words e/to-words)
(def from-longs e/from-longs)
(def most-significant-bits e/most-significant-bits)
(def least-significant-bits e/least-significant-bits)
(def random-uuid e/random-uuid)
(def squuid e/squuid)
(def squuid-time-millis e/squuid-time-millis)

