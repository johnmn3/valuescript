;; E0 (EVE-IN-LANDING-PLAN): the closure a program requiring eve composes — eve.flat.chunk, eve.map, eve.vec, eve.atom.
;; `scripts/vs-wasm-leg --print-argv compile` of this file lists every source the composition puts in front of it.
(ns closure.main (:require [eve.flat.chunk :as fc] [eve.map :as em] [eve.vec :as ev] [eve.atom :as ea]))
(println "CLOSURE" (some? fc/pack) (some? em/hash-map) (some? ev/eve-vec) (some? ea/atom))
