(ns g1-y2a-cce-where
  "G1 Y2a, WHERE g1_y2a_read_diag.vs's `RUN-TRIP form 43 throw {:vs-type \"java.lang.ClassCastException\", :message
   \"#object[]\"}` starts. The read_diag's program unchanged except: each task's body is wrapped in a try that answers
   [:task-threw i [<class> <message>] <stage>] (stage = the last step the task reached, kept in a
   task-local atom: :gate-inc, :spin, :rounds), and main's join of each future is wrapped in a try that answers [:join-threw
   [<class> <message>]]. A throw that escapes BOTH is main's own (the RUN-TRIP stays). Prints `results= [..]` — per
   future :ok, :task-threw or :join-threw — then the read_diag's agree line when both tasks finished."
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
(defn what [e] (if (map? e) [(:vs-type e) (:message e)] [:not-a-map (pr-str e)]))
(defn run-worker [ps gate i w]
  (let [st (atom :gate-inc)]
    (try
      (swap! gate inc)
      (reset! st :spin)
      (let [s (spin gate w)]
        (reset! st :rounds)
        [s (vs.thread/worker-id) (rounds-of ps i)])
      (catch :default e [:task-threw i (what e) @st]))))
(let [w 2
      ps (vec (repeatedly k mk))
      gate (atom 0)
      futs (mapv (fn [i] (thread-future (fn [] (run-worker ps gate i w)))) (range w))
      rr0 (mapv (fn [f] (try (thread-join f) (catch :default e [:join-threw (what e)]))) futs)]
  (println "results=" (mapv (fn [x] (if (keyword? (first x)) x [:ok (first x) (second x)])) rr0))
  (when (every? (fn [x] (not (keyword? (first x)))) rr0)
    (let [rs (mapv (fn [x] (nth x 2)) rr0)
          rounds (range k)
          winner-of (fn [r] (first (filter (fn [i] (true? (first (nth (nth rs i) r)))) (range w))))
          ok? (fn [r] (let [fin (second @(nth ps r))]
                        (every? (fn [i] (let [x (nth (nth rs i) r)]
                                          (and (= (second (second x)) fin) (= fin [(winner-of r) r])
                                               (= (second x) (nth x 2)))))
                                (range w))))]
      (println "rounds=" k "agree=" (count (filter ok? rounds))))))
