(ns vs.math
  "vs.math — eve's eve.math, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.math under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.math."
  (:refer-clojure :exclude [sqrt])
  (:require [eve.math :as e]))

(def sqrt e/sqrt)

