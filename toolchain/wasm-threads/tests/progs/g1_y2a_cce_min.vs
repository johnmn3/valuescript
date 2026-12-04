(ns g1-y2a-cce-min
  "G1 Y2a, the minimal repro of `RUN-TRIP form <k> throw {:vs-type \"java.lang.ClassCastException\", :message \"#object[]\"}`
   (g1_y2a_xfer_shape.vs step E): ONE thread-future spawned through `mapv (fn [i] …)`, joined through `mapv thread-join`,
   the task answering [i 7]. No atom, no race. The bisect's clean neighbours: a direct spawn joined through mapv (step G),
   a mapv spawn joined directly (step F), a direct spawn and join (step D). Prints `rs= [[0 7]]` when it reads clean."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [futs (mapv (fn [i] (thread-future (fn [] [i 7]))) (range 1))
      rs (mapv thread-join futs)]
  (println "rs=" rs))
