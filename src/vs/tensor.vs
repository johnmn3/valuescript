(ns vs.tensor
  "vs.tensor — eve's eve.tensor, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.tensor under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.tensor."
  (:refer-clojure :exclude [ITensorAccess tensor? from-array zeros ones shape dtype rank contiguous? mget mset! reshape transpose slice-axis emap ereduce to-array to-dataset])
  (:require [eve.tensor :as e]))

(def ITensorAccess e/ITensorAccess)
(def tensor? e/tensor?)
(def from-array e/from-array)
(def zeros e/zeros)
(def ones e/ones)
(def shape e/shape)
(def dtype e/dtype)
(def rank e/rank)
(def contiguous? e/contiguous?)
(def mget e/mget)
(def mset! e/mset!)
(def reshape e/reshape)
(def transpose e/transpose)
(def slice-axis e/slice-axis)
(def emap e/emap)
(def ereduce e/ereduce)
(def to-array e/to-array)
(def to-dataset e/to-dataset)

