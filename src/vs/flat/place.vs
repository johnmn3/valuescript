(ns vs.flat.place
  "vs.flat.place — eve's eve.flat.place, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.place under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.place."
  (:refer-clojure :exclude [normalize-image validate! placement-plan place! place-value place])
  (:require [eve.flat.place :as e]))

(def normalize-image e/normalize-image)
(def validate! e/validate!)
(def placement-plan e/placement-plan)
(def place! e/place!)
(def place-value e/place-value)
(def place e/place)

