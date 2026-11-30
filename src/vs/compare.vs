(ns vs.compare
  "vs.compare — eve's eve.compare, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.compare under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.compare."
  (:refer-clojure :exclude [IOrderKey compare])
  (:require [eve.compare :as e]))

(def IOrderKey e/IOrderKey)
(def compare e/compare)

