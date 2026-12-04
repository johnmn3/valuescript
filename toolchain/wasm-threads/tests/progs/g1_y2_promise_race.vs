(ns g1-y2-promise-race
  "G1 Y2, the mesh leg of vs/test/vs/promise_atom_test.vs: W workers race to deliver distinct values [i r] to the SAME
   promise, one promise per round r (K rounds); each worker counts the rounds it won (deliver answered the promise) and
   reads every round's value after its own deliver. Every round must have exactly one winner, whose value every worker
   reads. A deliver that reads the state, then writes, lets two workers both win a round (and read different values).
   A start gate (an atom both workers count into) lines the workers up so the rounds overlap.
   Replay-safe (l07_atom_contention.vs, g1_y1_var_contention.vs): defonce, and the joins checked before the print
   (a replayed join answers a dummy). Prints `rounds= K one-winner= <n> agree= <n> expected= K`."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def k 3000)
(defonce ps (vec (repeatedly k promise)))
(defonce gate (atom 0))
(defn run-worker [i w]
  (swap! gate inc)
  (loop [s 0] (when (and (< @gate w) (< s 100000000)) (recur (inc s))))
  (loop [r 0 wins []]
    (if (< r k)
      (let [p (nth ps r)
            won (identical? p (deliver p [i r]))]
        (recur (inc r) (conj wins [won @p])))
      wins)))
(let [w 2
      futs (mapv (fn [i] (thread-future (fn [] (run-worker i w)))) (range w))
      rs (mapv thread-join futs)]
  (when (every? vector? rs)
    (let [rounds (range k)
          one (count (filter (fn [r] (= 1 (count (filter (fn [wr] (first (nth wr r))) rs)))) rounds))
          agree (count (filter (fn [r]
                                 (let [v (second (nth (first rs) r))
                                       winner (first (filter (fn [i] (first (nth (nth rs i) r))) (range w)))]
                                   (and (every? (fn [wr] (= v (second (nth wr r)))) rs)
                                        (= v [winner r])
                                        (= v (deref (nth ps r) 0 :undelivered)))))
                               rounds))]
      (println "rounds=" k "one-winner=" one "agree=" agree "expected=" k))))
