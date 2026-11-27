(ns vs.flat.source
  "vs.flat.source — eve's eve.flat.source, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.source under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.source."
  (:refer-clojure :exclude [IFieldSource ISister])
  (:require [eve.flat.source :as e]))

(def IFieldSource e/IFieldSource)
(def ISister e/ISister)

