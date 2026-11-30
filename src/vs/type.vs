(ns vs.type
  "vs.type — eve's eve.type, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.type under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.type."
  (:refer-clojure :exclude [type-token instance-of? token instance?])
  (:require [eve.type :as e]))

(def type-token e/type-token)
(def instance-of? e/instance-of?)
(defmacro token [& args] `(eve.type/token ~@args))
(defmacro instance? [& args] `(eve.type/instance? ~@args))
