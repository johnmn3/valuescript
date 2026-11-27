(ns vs.flat
  "vs.flat — eve's eve.flat, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat."
  (:refer-clojure :exclude [detach place transfer! pack open open-checked bytes])
  (:require [eve.flat :as e]))

(def detach e/detach)
(def place e/place)
(def transfer! e/transfer!)
(def pack e/pack)
(def open e/open)
(def open-checked e/open-checked)
(def bytes e/bytes)

