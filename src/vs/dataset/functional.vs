(ns vs.dataset.functional
  "vs.dataset.functional — eve's eve.dataset.functional, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.dataset.functional under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.dataset.functional."
  (:refer-clojure :exclude [add sub mul div sum mean min-val max-val gt lt eq emap emap2])
  (:require [eve.dataset.functional :as e]))

(def add e/add)
(def sub e/sub)
(def mul e/mul)
(def div e/div)
(def sum e/sum)
(def mean e/mean)
(def min-val e/min-val)
(def max-val e/max-val)
(def gt e/gt)
(def lt e/lt)
(def eq e/eq)
(def emap e/emap)
(def emap2 e/emap2)

