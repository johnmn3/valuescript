(ns vs.alpha
  "vs.alpha — eve's eve.alpha, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.alpha under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.alpha."
  (:refer-clojure :exclude [deftype extend-type $ api-defs])
  (:require [eve.alpha :as e]))

(defmacro deftype [& args] `(eve.alpha/deftype ~@args))
(defmacro extend-type [& args] `(eve.alpha/extend-type ~@args))
(defmacro $ [& args] `(eve.alpha/$ ~@args))
(defmacro api-defs [& args] `(eve.alpha/api-defs ~@args))
