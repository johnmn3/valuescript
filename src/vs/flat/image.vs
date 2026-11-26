(ns vs.flat.image
  "vs.flat.image — eve's eve.flat.image, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.image under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.image."
  (:refer-clojure :exclude [read-i32-at content-size-in content-size detach-image detach open-image image-bytes image-length image-root image-blocks image-relocations image-view read-value image-value])
  (:require [eve.flat.image :as e]))

(def read-i32-at e/read-i32-at)
(def content-size-in e/content-size-in)
(def content-size e/content-size)
(def detach-image e/detach-image)
(def detach e/detach)
(def open-image e/open-image)
(def image-bytes e/image-bytes)
(def image-length e/image-length)
(def image-root e/image-root)
(def image-blocks e/image-blocks)
(def image-relocations e/image-relocations)
(def image-view e/image-view)
(def read-value e/read-value)
(def image-value e/image-value)

