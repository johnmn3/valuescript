(ns vs.retire
  "vs.retire — eve's eve.retire, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.retire under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.retire."
  (:refer-clojure :exclude [u32 children reach])
  (:require [eve.retire :as e]))

(def u32 e/u32)
(def children e/children)
(def reach e/reach)

