(ns vs.dataset.argops
  "vs.dataset.argops — eve's eve.dataset.argops, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.dataset.argops under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.dataset.argops."
  (:refer-clojure :exclude [argsort argfilter argmin argmax arggroup take-indices])
  (:require [eve.dataset.argops :as e]))

(def argsort e/argsort)
(def argfilter e/argfilter)
(def argmin e/argmin)
(def argmax e/argmax)
(def arggroup e/arggroup)
(def take-indices e/take-indices)

