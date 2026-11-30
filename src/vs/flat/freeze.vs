(ns vs.flat.freeze
  "vs.flat.freeze — eve's eve.flat.freeze, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.freeze under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.freeze."
  (:refer-clojure :exclude [write-chain! frame-stream unframe-stream read-chain-bytes chain-digest-words dispose-chain! plain-of open-stream frozen-value enter-checked! freeze-value deliver-flat deliver-atom refreeze refreeze!])
  (:require [eve.flat.freeze :as e]))

(def write-chain! e/write-chain!)
(def frame-stream e/frame-stream)
(def unframe-stream e/unframe-stream)
(def read-chain-bytes e/read-chain-bytes)
(def chain-digest-words e/chain-digest-words)
(def dispose-chain! e/dispose-chain!)
(def plain-of e/plain-of)
(def open-stream e/open-stream)
(def frozen-value e/frozen-value)
(def enter-checked! e/enter-checked!)
(def freeze-value e/freeze-value)
(def deliver-flat e/deliver-flat)
(def deliver-atom e/deliver-atom)
(def refreeze e/refreeze)
(def refreeze! e/refreeze!)

