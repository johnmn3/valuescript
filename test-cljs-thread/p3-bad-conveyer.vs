(ns p3-bad-conveyer
  ;; MUST NOT COMPILE: a vector literal in first position is the conveyer slot, not a body.
  ;; The runner asserts the compile fails and names the conveyer rule.
  (:require [cljs-thread.core :refer [future]]))

(println @(future [1 2 3]))
