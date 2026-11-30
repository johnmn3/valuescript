(ns vs.deftype
  "vs.deftype — eve's eve.deftype, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.deftype under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.deftype."
  (:refer-clojure :exclude [deftype eve-extend-type extend-host-vectors])
  (:require [eve.deftype :as e]))

(defmacro deftype [& args] `(eve.deftype/deftype ~@args))
(defmacro eve-extend-type [& args] `(eve.deftype/eve-extend-type ~@args))
(defmacro extend-host-vectors [& args] `(eve.deftype/extend-host-vectors ~@args))
