(ns vs.set
  "vs.set — eve's eve.set, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.set under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.set."
  (:refer-clojure :exclude [EveHashSet-type-id hamt-conj hamt-val-reduce write-set-header! read-set-header dispose! retire-replaced-path! retire-tree-diff! register-set-kind! eve-set? collect-hamt-offsets collect-retire-diff-offsets hash-set-from-header empty-hash-set hash-set collect-member-path-diff-offsets eve-hash-set? reset-pools!])
  (:require [eve.set :as e]))

(def EveHashSet-type-id e/EveHashSet-type-id)
(def hamt-conj e/hamt-conj)
(def hamt-val-reduce e/hamt-val-reduce)
(def write-set-header! e/write-set-header!)
(def read-set-header e/read-set-header)
(def dispose! e/dispose!)
(def retire-replaced-path! e/retire-replaced-path!)
(def retire-tree-diff! e/retire-tree-diff!)
(def register-set-kind! e/register-set-kind!)
(def eve-set? e/eve-set?)
(def collect-hamt-offsets e/collect-hamt-offsets)
(def collect-retire-diff-offsets e/collect-retire-diff-offsets)
(def hash-set-from-header e/hash-set-from-header)
(def empty-hash-set e/empty-hash-set)
(def hash-set e/hash-set)
(def collect-member-path-diff-offsets e/collect-member-path-diff-offsets)
(def eve-hash-set? e/eve-hash-set?)
(def reset-pools! e/reset-pools!)

