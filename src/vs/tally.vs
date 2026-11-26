(ns vs.tally
  "vs.tally — eve's eve.tally, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.tally under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.tally."
  (:refer-clojure :exclude [root-kind hold! hold-cache! drop! register-parker! unregister-parker! store! placed-write-count register-placed! forget-placed! hold-root! drop-root! free-unheld! free-unreached! count-of flush!])
  (:require [eve.tally :as e]))

(def root-kind e/root-kind)
(def hold! e/hold!)
(def hold-cache! e/hold-cache!)
(def drop! e/drop!)
(def register-parker! e/register-parker!)
(def unregister-parker! e/unregister-parker!)
(def store! e/store!)
(def placed-write-count e/placed-write-count)
(def register-placed! e/register-placed!)
(def forget-placed! e/forget-placed!)
(def hold-root! e/hold-root!)
(def drop-root! e/drop-root!)
(def free-unheld! e/free-unheld!)
(def free-unreached! e/free-unreached!)
(def count-of e/count-of)
(def flush! e/flush!)

