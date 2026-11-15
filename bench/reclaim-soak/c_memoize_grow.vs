;; c_memoize_grow — a memoized fn over FRESH arguments: the cache grows by design (W entries a round); its twin
;; c_memo_atom_grow grows a map in an atom by the same W entries a round through swap! — the difference per round is
;; what the memoize cache's write (rt-atom-write!, no retire: core.vs prog memoize) leaves beside the cache itself
(ns c-memoize-grow (:require [soak-lib :as s]))
(def W 50)
(def f (memoize (fn [x] x)))
(defn round [r] (dotimes [i W] (f (+ 100000 (* r W) i))))
(s/soak "c_memoize_grow" 200 20 round)
