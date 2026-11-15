(ns g1-y2a-xfer-shape
  "G1 Y2a, the third bisect: g1_y2a_xfer_two.vs trips at its FIRST step (ONE task spawned and joined through mapv,
   entries [i r [i r]], K a def) while g1_y2a_xfer_steps.vs step 4 (one task spawned and joined directly, entries
   [i r], n a parameter) reads clean. One task per step, each printed before the next:
   D direct spawn + direct join, xfer_two's build (K a def, [i r [i r]]);
   G direct spawn, joined through mapv;
   F spawned through mapv (fn [i] …) over (range 1), joined directly (nth futs 0);
   E spawned and joined through mapv, the task answers [i 7]. Prints `step X ok …`."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def k 3000)
(defn build [i]
  (loop [r 0 out []]
    (if (< r k) (recur (inc r) (conj out [i r [i r]])) out)))
(defn bad-of [v i]
  (loop [r 0 b 0]
    (if (< r k) (recur (inc r) (if (= (nth v r) [i r [i r]]) b (inc b))) b)))
(let [f (thread-future (fn [] (build 0)))
      a (thread-join f)]
  (println "step D ok bad=" (bad-of a 0)))
(let [f (thread-future (fn [] (build 0)))
      rs (mapv thread-join [f])]
  (println "step G ok bad=" (bad-of (nth rs 0) 0)))
(let [futs (mapv (fn [i] (thread-future (fn [] (build i)))) (range 1))
      a (thread-join (nth futs 0))]
  (println "step F ok bad=" (bad-of a 0)))
(let [futs (mapv (fn [i] (thread-future (fn [] [i 7]))) (range 1))
      rs (mapv thread-join futs)]
  (println "step E ok" rs))
