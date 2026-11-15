(ns g1-y2a-read-diag
  "G1 Y2a, the diagnosis of g1_y2_promise_protocol.vs's `agree=`: the same race (W=2 workers, a start gate, K rounds,
   one atom [0 nil] a round, deliver = one compare-and-set! from unset), each worker recording per round
   [won a1 a2]: a1 = the whole state @c read right after its own deliver, a2 = a second @c read after it; and the
   spins it waited at the gate (a worker that hit the 1e8 cap ran ALONE: no race). Main splits the disagreeing rounds
   by WHICH clause of the protocol program's `agree` fails and prints the first ones whole.
   Prints `gate-spins= [..]`, `won-kinds= {..}`, `rounds= K one-winner= n agree= n x-worker= n not-winner= n
   not-final= n reread-differs= n`, then up to 6 `bad r= …` lines."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def k 3000)
(defn mk [] (atom [0 nil]))
(defn dlv [c v]
  (loop [i 0]
    (let [s @c]
      (if (= 0 (first s))
        (if (compare-and-set! c s [1 v]) true (if (< i 1000) (recur (inc i)) :cap))
        false))))
(defn spin [gate w]
  (loop [s 0] (if (and (< @gate w) (< s 100000000)) (recur (inc s)) s)))
(defn rounds-of [ps i]
  (loop [r 0 out []]
    (if (< r k)
      (let [c (nth ps r)
            won (dlv c [i r])
            a1 @c
            a2 @c]
        (recur (inc r) (conj out [won a1 a2])))
      out)))
(defn run-worker [ps gate i w]
  (swap! gate inc)
  (let [s (spin gate w)]
    [s (vs.thread/worker-id) (rounds-of ps i)]))
(let [w 2
      ps (vec (repeatedly k mk))
      gate (atom 0)
      futs (mapv (fn [i] (thread-future (fn [] (run-worker ps gate i w)))) (range w))
      rr0 (mapv thread-join futs)]
  (when (every? vector? rr0)
    (println "gate-spins=" (mapv first rr0) "worker-ids=" (mapv second rr0))
    (let [rs (mapv (fn [x] (nth x 2)) rr0)
          rounds (range k)
          winner-of (fn [r] (first (filter (fn [i] (true? (first (nth (nth rs i) r)))) (range w))))
          val-of (fn [i r] (second (second (nth (nth rs i) r))))
          one (count (filter (fn [r] (= 1 (count (filter (fn [wr] (true? (first (nth wr r)))) rs)))) rounds))
          xw (filter (fn [r] (not (every? (fn [i] (= (val-of 0 r) (val-of i r))) (range w)))) rounds)
          nw (filter (fn [r] (not (every? (fn [i] (= (val-of i r) [(winner-of r) r])) (range w)))) rounds)
          nf (filter (fn [r] (not (every? (fn [i] (= (val-of i r) (second @(nth ps r)))) (range w)))) rounds)
          rd (filter (fn [r] (not (every? (fn [i] (= (second (nth (nth rs i) r)) (nth (nth (nth rs i) r) 2))) (range w))))
                     rounds)
          bad (distinct (concat xw nw nf rd))]
      (println "won-kinds=" (frequencies (map (fn [wr] (first wr)) (apply concat rs))))
      (println "rounds=" k "one-winner=" one "agree=" (- k (count bad)) "x-worker=" (count xw) "not-winner=" (count nw)
               "not-final=" (count nf) "reread-differs=" (count rd))
      (doseq [r (take 6 bad)]
        (println "bad r=" r "winner=" (winner-of r) "w0=" (nth (nth rs 0) r) "w1=" (nth (nth rs 1) r)
                 "final=" @(nth ps r))))))
