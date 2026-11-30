(ns vs.flat.check
  "vs.flat.check — eve's eve.flat.check, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.check under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.check."
  (:refer-clojure :exclude [checked? checked-bytes require-checked open-checked check])
  (:require [eve.flat.check :as e]))

(def checked? e/checked?)
(def checked-bytes e/checked-bytes)
(def require-checked e/require-checked)
(def open-checked e/open-checked)
(def check e/check)

