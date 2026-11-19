;; S0 control: VS's own probe may require eve.* (scripts/vs-wasm-leg THE INTERNAL EVE); a user program may not
(ns s0.main (:require [eve.map :as em]))
(println "S0-INTERNAL" em/SHIFT_STEP em/MASK)
