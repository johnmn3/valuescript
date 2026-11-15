(ns g1-y2a-result-xfer
  "G1 Y2a, the minimal repro with NO atom and NO race: does a thread-future's RESULT survive to its joiner? W=2 workers,
   each task builds and returns a vector of K entries [i r [i r]] (the read_diag's result shape: a vector of small
   vectors); main joins both, allocates after the joins as the read_diag's agree pass does, then checks every entry.
   On this pair the thread transform wires no hold for a task's result (vs/wasm-threads/transform.py ~:1061-1070:
   prog:vs.core/rt-unit-end-hold and rt-take are link stubs in the program) and the task's scope close tosses what the
   task allocated. Prints `rounds= K workers= W junk= n bad= n expected-bad= 0`; a bad > 0, or a throw, is the result
   transfer failing with no atom involved."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def k 3000)
(defn build [i]
  (loop [r 0 out []]
    (if (< r k) (recur (inc r) (conj out [i r [i r]])) out)))
(defn bad-of [rs i]
  (loop [r 0 n 0]
    (if (< r k)
      (recur (inc r) (if (= (nth (nth rs i) r) [i r [i r]]) n (inc n)))
      n)))
(let [w 2
      futs (mapv (fn [i] (thread-future (fn [] (build i)))) (range w))
      rs (mapv thread-join futs)
      junk (mapv (fn [r] [r r [r r]]) (range k))
      bad (+ (bad-of rs 0) (bad-of rs 1))]
  (println "rounds=" k "workers=" w "junk=" (count junk) "bad=" bad "expected-bad= 0"))
