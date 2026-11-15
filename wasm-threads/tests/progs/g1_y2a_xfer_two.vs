(ns g1-y2a-xfer-two
  "G1 Y2a, the second bisect: g1_y2a_xfer_steps.vs reads ONE task's 3000-entry result clean (step 4 bad= 0), while
   g1_y2a_result_xfer.vs (TWO tasks, spawned and joined through mapv) trips `ClassCastException #object[]`. Steps, each
   joined and printed before the next (the last line printed names the last clean step):
   C one task spawned and joined through mapv; A two tasks spawned and joined directly (no mapv), both running at once;
   B two tasks spawned and joined through mapv (result_xfer's shape). Entries [i r [i r]], 3000 a task, every entry
   compared. Prints `step X ok bad= n`."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def k 3000)
(defn build [i]
  (loop [r 0 out []]
    (if (< r k) (recur (inc r) (conj out [i r [i r]])) out)))
(defn bad-of [v i]
  (loop [r 0 b 0]
    (if (< r k) (recur (inc r) (if (= (nth v r) [i r [i r]]) b (inc b))) b)))
(let [futs (mapv (fn [i] (thread-future (fn [] (build i)))) (range 1))
      rs (mapv thread-join futs)]
  (println "step C ok bad=" (bad-of (nth rs 0) 0)))
(let [f0 (thread-future (fn [] (build 0)))
      f1 (thread-future (fn [] (build 1)))
      a (thread-join f0)
      b (thread-join f1)]
  (println "step A ok bad=" (+ (bad-of a 0) (bad-of b 1))))
(let [futs (mapv (fn [i] (thread-future (fn [] (build i)))) (range 2))
      rs (mapv thread-join futs)]
  (println "step B ok bad=" (+ (bad-of (nth rs 0) 0) (bad-of (nth rs 1) 1))))
