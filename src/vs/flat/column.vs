(ns vs.flat.column
  "vs.flat.column — eve's eve.flat.column, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.flat.column under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.flat.column."
  (:refer-clojure :exclude [encode-column encode-batch encode-batch-rows open-column column-span open-batch col-ref col-values batch-cell batch-row batch-values scan-sum count-eq indices-eq typed-array-view])
  (:require [eve.flat.column :as e]))

(def encode-column e/encode-column)
(def encode-batch e/encode-batch)
(def encode-batch-rows e/encode-batch-rows)
(def open-column e/open-column)
(def column-span e/column-span)
(def open-batch e/open-batch)
(def col-ref e/col-ref)
(def col-values e/col-values)
(def batch-cell e/batch-cell)
(def batch-row e/batch-row)
(def batch-values e/batch-values)
(def scan-sum e/scan-sum)
(def count-eq e/count-eq)
(def indices-eq e/indices-eq)
(def typed-array-view e/typed-array-view)

