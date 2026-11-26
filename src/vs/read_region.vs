(ns vs.read-region
  "vs.read-region — eve's eve.read-region, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.read-region under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.read-region."
  (:refer-clojure :exclude [active? hold! on-exit! run])
  (:require [eve.read-region :as e]))

(def active? e/active?)
(def hold! e/hold!)
(def on-exit! e/on-exit!)
(def run e/run)

