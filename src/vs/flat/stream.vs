(ns vs.flat.stream
  "vs.flat.stream — eve's eve.flat.stream, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.stream under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.stream."
  (:refer-clojure :exclude [walk-count walk-value-count])
  (:require [eve.flat.stream :as e]))

(def walk-count e/walk-count)
(def walk-value-count e/walk-value-count)

