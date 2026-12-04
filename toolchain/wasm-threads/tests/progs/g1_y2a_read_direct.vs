(ns g1-y2a-read-direct
  "G1 Y2a, g1_y2a_read_inband.vs (the read_diag's race, records carried in atoms main made) with the two tasks spawned
   and joined DIRECTLY — f0 / f1 let-bound, each joined by name — instead of through `mapv (fn [i] (thread-future …))`
   and `mapv thread-join`: that spawn-and-join shape trips `ClassCastException #object[]` with no atom at all
   (g1_y2a_cce_min.vs), and every read_diag / read_inband run that tripped used it. The race, the records, the four
   splits and the printed lines are the read_diag's, unchanged."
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
(defn run-worker [ps gate outs i w]
  (swap! gate inc)
  (let [s (spin gate w)
        recs (rounds-of ps i)]
    (reset! (nth outs i) [s (vs.thread/worker-id) recs])
    nil))
(let [w 2
      ps (vec (repeatedly k mk))
      gate (atom 0)
      outs (vec (repeatedly w (fn [] (atom nil))))
      f0 (thread-future (fn [] (run-worker ps gate outs 0 w)))
      f1 (thread-future (fn [] (run-worker ps gate outs 1 w)))
      j0 (thread-join f0)
      j1 (thread-join f1)
      rr0 [@(nth outs 0) @(nth outs 1)]]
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
