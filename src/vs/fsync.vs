(ns vs.fsync
  "vs.fsync — eve's eve.fsync, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.fsync under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.fsync."
  (:refer-clojure :exclude [register! available? sync-files!])
  (:require [eve.fsync :as e]))

(def register! e/register!)
(def available? e/available?)
(def sync-files! e/sync-files!)

