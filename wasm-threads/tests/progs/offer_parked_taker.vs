(ns offer-parked-taker
  "L13 C11/C12 (mesh; carries m4's `offer!` with a parked reader): a worker parks in `<!!`; `offer!` hands it the
   value and answers true; the reader receives it. VSv1: runtime.js :6076 (offer! answers true only when a taker is
   parked). Expected: offer= [true :v]."
  (:require [vs.thread :refer [worker-id]]))
(when (zero? (worker-id))
  (let [s (stream)
        r (future (<!! s))]
    (Thread/sleep 200)
    (println "offer=" (pr-str [(offer! s :v) @r]))))
