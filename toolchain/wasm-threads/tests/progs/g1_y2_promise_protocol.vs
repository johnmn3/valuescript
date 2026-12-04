(ns g1-y2-promise-protocol
  "G1 Y2, the PROTOCOL of the fix run on any pair: core.vs's new promise (an fn over its ephemeral atom [0 nil] unset /
   [1 v] delivered; deliver = ONE compare-and-set! from unset, a lost commit re-read) written with the public atom API,
   raced exactly as g1_y2_promise_race.vs races clojure.core/promise: W workers, a start gate, K rounds, one promise a
   round. Every round must have exactly one winner, whose value every worker reads.
   The atoms live in the main form's let and the futures close over them (l07_atom_contention.vs's shape).
   Prints `rounds= K one-winner= <n> agree= <n> expected= K`."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def k 3000)
(defn mk [] (atom [0 nil]))
(defn dlv [c v]
  (loop [i 0]
    (let [s @c]
      (if (= 0 (first s))
        (if (compare-and-set! c s [1 v]) true (if (< i 1000) (recur (inc i)) :cap))
        false))))
(defn run-worker [ps gate i w]
  (swap! gate inc)
  (loop [s 0] (when (and (< @gate w) (< s 100000000)) (recur (inc s))))
  (loop [r 0 wins []]
    (if (< r k)
      (let [c (nth ps r)
            won (dlv c [i r])]
        (recur (inc r) (conj wins [won (second @c)])))
      wins)))
(let [w 2
      ps (vec (repeatedly k mk))
      gate (atom 0)
      futs (mapv (fn [i] (thread-future (fn [] (run-worker ps gate i w)))) (range w))
      rs (mapv thread-join futs)]
  (when (every? vector? rs)
    (let [rounds (range k)
          one (count (filter (fn [r] (= 1 (count (filter (fn [wr] (true? (first (nth wr r)))) rs)))) rounds))
          agree (count (filter (fn [r]
                                 (let [v (second (nth (first rs) r))
                                       winner (first (filter (fn [i] (true? (first (nth (nth rs i) r)))) (range w)))]
                                   (and (every? (fn [wr] (= v (second (nth wr r)))) rs)
                                        (= v [winner r])
                                        (= v (second @(nth ps r))))))
                               rounds))]
      (println "rounds=" k "one-winner=" one "agree=" agree "expected=" k))))
