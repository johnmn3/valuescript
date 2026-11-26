(ns vs.alpha.ds
  "vs.alpha.ds — eve's eve.alpha.ds, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.alpha.ds under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.alpha.ds."
  (:refer-clojure :exclude [dataset dataset? column column-names row-count dtypes select-columns add-column drop-column rename-columns reindex filter-rows sort-by-column head tail slice])
  (:require [eve.alpha.ds :as e]))

(def dataset e/dataset)
(def dataset? e/dataset?)
(def column e/column)
(def column-names e/column-names)
(def row-count e/row-count)
(def dtypes e/dtypes)
(def select-columns e/select-columns)
(def add-column e/add-column)
(def drop-column e/drop-column)
(def rename-columns e/rename-columns)
(def reindex e/reindex)
(def filter-rows e/filter-rows)
(def sort-by-column e/sort-by-column)
(def head e/head)
(def tail e/tail)
(def slice e/slice)

