(ns em4.differential-eve-sorted
    "EM4 C5: em4.differential-eve with eve.sorted's constructors — every kind of the suite, sorted map and set included.
   The JVM and babashka replays use this one; the VS program (vs_differential.vs) uses em4.differential-eve alone."
    (:require [em4.differential-eve :as de]
              [eve.sorted :as so]))

(defn impl-eve
      "eve's collections through eve.core, sorted map and set included"
      []
      (de/impl-eve {:sorted-map so/sorted-map :sorted-set so/sorted-set
                    :subseq (fn [c test k] (so/subseq c test k)) :rsubseq (fn [c test k] (so/rsubseq c test k))}))
