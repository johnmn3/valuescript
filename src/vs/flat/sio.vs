(ns vs.flat.sio
  "vs.flat.sio — eve's eve.flat.sio, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.sio under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.sio."
  (:refer-clojure :exclude [IBlockSize IFlatSioState builder-sio view-sio builder-bytes builder-length block-size])
  (:require [eve.flat.sio :as e]))

(def IBlockSize e/IBlockSize)
(def IFlatSioState e/IFlatSioState)
(def builder-sio e/builder-sio)
(def view-sio e/view-sio)
(def builder-bytes e/builder-bytes)
(def builder-length e/builder-length)
(def block-size e/block-size)

