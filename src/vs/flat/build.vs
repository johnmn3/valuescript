(ns vs.flat.build
  "vs.flat.build — eve's eve.flat.build, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.build under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.build."
  (:refer-clojure :exclude [new-sio allocations alloc-count read-i32-at build-value image-tables build! image build-image])
  (:require [eve.flat.build :as e]))

(def new-sio e/new-sio)
(def allocations e/allocations)
(def alloc-count e/alloc-count)
(def read-i32-at e/read-i32-at)
(def build-value e/build-value)
(def image-tables e/image-tables)
(def build! e/build!)
(def image e/image)
(def build-image e/build-image)

