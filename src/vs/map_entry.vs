(ns vs.map-entry
  "vs.map-entry — eve's eve.map-entry, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.map-entry under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.map-entry."
  (:refer-clojure :exclude [map-entry])
  (:require [eve.map-entry :as e]))

(def map-entry e/map-entry)

