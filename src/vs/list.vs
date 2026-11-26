(ns vs.list
  "vs.list — eve's eve.list, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.list under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.list."
  (:refer-clojure :exclude [EveList-type-id SabList-type-id read-node-value read-node-next write-list-header! read-list-header dispose! retire-replaced-chain! collect-retire-diff-offsets list-from-header empty-list eve-list empty-sab-list sab-list eve-list? reset-pools!])
  (:require [eve.list :as e]))

(def EveList-type-id e/EveList-type-id)
(def SabList-type-id e/SabList-type-id)
(def read-node-value e/read-node-value)
(def read-node-next e/read-node-next)
(def write-list-header! e/write-list-header!)
(def read-list-header e/read-list-header)
(def dispose! e/dispose!)
(def retire-replaced-chain! e/retire-replaced-chain!)
(def collect-retire-diff-offsets e/collect-retire-diff-offsets)
(def list-from-header e/list-from-header)
(def empty-list e/empty-list)
(def eve-list e/eve-list)
(def empty-sab-list e/empty-sab-list)
(def sab-list e/sab-list)
(def eve-list? e/eve-list?)
(def reset-pools! e/reset-pools!)

