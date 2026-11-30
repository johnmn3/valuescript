(ns vs.dataset.batch
  "vs.dataset.batch — eve's eve.dataset.batch, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.dataset.batch under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.dataset.batch."
  (:refer-clojure :exclude [values->batch dataset->batch open-batch batch->values batch->dataset])
  (:require [eve.dataset.batch :as e]))

(def values->batch e/values->batch)
(def dataset->batch e/dataset->batch)
(def open-batch e/open-batch)
(def batch->values e/batch->values)
(def batch->dataset e/batch->dataset)

