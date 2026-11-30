(ns vs.flat.io
  "vs.flat.io — eve's eve.flat.io, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.io under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.io."
  (:refer-clojure :exclude [eof IWriterState IReaderState])
  (:require [eve.flat.io :as e]))

(def eof e/eof)
(def IWriterState e/IWriterState)
(def IReaderState e/IReaderState)

