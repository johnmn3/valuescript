(ns vs.edn
  "vs.edn — eve's eve.edn, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.edn under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.edn."
  (:refer-clojure :exclude [read-string read])
  (:require [eve.edn :as e]))

(def read-string e/read-string)
(def read e/read)

