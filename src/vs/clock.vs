(ns vs.clock
  "vs.clock — eve's eve.clock, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.clock under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.clock."
  (:refer-clojure :exclude [current-time-millis])
  (:require [eve.clock :as e]))

(def current-time-millis e/current-time-millis)

