;; a_map_assoc — suspect class A: an atom holding an N-entry map, W statement swap!s of a KNOWN fn (assoc) a round,
;; each replacing one entry's value. The retire's settle scans the new value (and the escape mark's version): past
;; RT_SCAN_BUDGET (32,768 visits; ~2 a map entry) the scan is inconclusive and the write releases nothing (rule 12,
;; leak over UAF) unless the deferred queue repays it. Run at N = 100 … 20,000 (-D N=…) to find the line.
(ns a-map-assoc (:require [soak-lib :as s]))
(def N 1000)
(def W 20)
(def a (atom (zipmap (range N) (range N))))
(defn round [r]
  (dotimes [i W]
    (swap! a assoc (mod (+ (* r W) i) N) (+ 5000 r))))
(s/soak "a_map_assoc" 100 10 round)
(println "count" (count @a))
