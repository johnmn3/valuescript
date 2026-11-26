(ns vs.flat.transfer
  "vs.flat.transfer — eve's eve.flat.transfer, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.transfer under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.transfer."
  (:refer-clojure :exclude [block-scan fetch-block detach place-image! transfer! transfer-direct! zip-root! zip-nested])
  (:require [eve.flat.transfer :as e]))

(def block-scan e/block-scan)
(def fetch-block e/fetch-block)
(def detach e/detach)
(def place-image! e/place-image!)
(def transfer! e/transfer!)
(def transfer-direct! e/transfer-direct!)
(def zip-root! e/zip-root!)
(def zip-nested e/zip-nested)

