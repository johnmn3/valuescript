(ns vs.protocol
  "vs.protocol — eve's eve.protocol, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.protocol under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.protocol."
  (:refer-clojure :exclude [defprotocol])
  (:require [eve.protocol :as e]))

(defmacro defprotocol [& args] `(eve.protocol/defprotocol ~@args))
