(ns vs.digest
  "vs.digest — eve's eve.digest, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.digest under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.digest."
  (:refer-clojure :exclude [cache-block root-digest digest-words-of latch-digest-words! root-hash digest-verdict])
  (:require [eve.digest :as e]))

(def cache-block e/cache-block)
(def root-digest e/root-digest)
(def digest-words-of e/digest-words-of)
(def latch-digest-words! e/latch-digest-words!)
(def root-hash e/root-hash)
(def digest-verdict e/digest-verdict)

