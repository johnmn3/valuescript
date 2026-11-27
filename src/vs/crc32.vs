(ns vs.crc32
  "vs.crc32 — eve's eve.crc32, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.crc32 under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.crc32."
  (:refer-clojure :exclude [crc32-portable crc32])
  (:require [eve.crc32 :as e]))

(def crc32-portable e/crc32-portable)
(def crc32 e/crc32)

