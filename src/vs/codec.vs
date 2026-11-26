(ns vs.codec
  "vs.codec — eve's eve.codec (a value ⇄ eve's bytes; FORMAT-V1), the one public API (John's layering, 2026-11-26;
   INSPECT-SIMULATOR-PLAN U1 L6): eve's own implementation, every public name under a vs.* name. A program names this
   namespace, never eve.codec."
  (:refer-clojure :exclude [encode-sab-pointer encode-eve-pointer host-bytes? eve-bytes->value value->eve-bytes register-collection-writer! write-collection! value+sio->eve-bytes encode-value encode-val encode-val-out-of-line encode-key decode encode-fresh-pointer set-direct-map-encoder!])
  (:require [eve.codec :as e]))

(def encode-sab-pointer e/encode-sab-pointer)
(def encode-eve-pointer e/encode-eve-pointer)
(def host-bytes? e/host-bytes?)
(def eve-bytes->value e/eve-bytes->value)
(def value->eve-bytes e/value->eve-bytes)
(def register-collection-writer! e/register-collection-writer!)
(def write-collection! e/write-collection!)
(def value+sio->eve-bytes e/value+sio->eve-bytes)
(def encode-value e/encode-value)
(def encode-val e/encode-val)
(def encode-val-out-of-line e/encode-val-out-of-line)
(def encode-key e/encode-key)
(def decode e/decode)
(def encode-fresh-pointer e/encode-fresh-pointer)
(def set-direct-map-encoder! e/set-direct-map-encoder!)

