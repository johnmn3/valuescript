(ns vs.view
  "vs.view — eve's eve.view, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.view under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.view."
  (:refer-clojure :exclude [sweep! available? set-read-end! read-end-mode IView view? flat wrap])
  (:require [eve.view :as e]))

(def sweep! e/sweep!)
(def available? e/available?)
(def set-read-end! e/set-read-end!)
(def read-end-mode e/read-end-mode)
(def IView e/IView)
(def view? e/view?)
(def flat e/flat)
(def wrap e/wrap)

