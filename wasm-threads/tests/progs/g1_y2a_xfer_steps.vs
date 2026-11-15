(ns g1-y2a-xfer-steps
  "G1 Y2a, where main's read of WORKER-BUILT values starts to throw (g1_y2a_result_xfer.vs and g1_y2a_read_inband.vs
   both trip `ClassCastException #object[]` in main after the joins). No atom race; one thread-future per step, joined,
   then main reads what came back and prints a line, so the last line printed names the last step that read clean:
   step 1 a task's [i 7]; step 2 a task's (vec (range 100)) summed; step 3 a task's 40-entry conj-built vector of [i r];
   step 4 the same at 3000 entries (the read_diag's size), every entry compared; step 5 = step 4 carried in an atom main
   made (the task reset!s it, returns nil). Prints `step N ok …` per step."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn build [i n]
  (loop [r 0 out []]
    (if (< r n) (recur (inc r) (conj out [i r])) out)))
(defn bad-of [v i n]
  (loop [r 0 b 0]
    (if (< r n) (recur (inc r) (if (= (nth v r) [i r]) b (inc b))) b)))
(defn sum-of [v]
  (loop [r 0 s 0] (if (< r (count v)) (recur (inc r) (+ s (nth v r))) s)))
(let [a (thread-join (thread-future (fn [] [1 7])))]
  (println "step 1 ok" (= a [1 7]) a))
(let [b (thread-join (thread-future (fn [] (vec (range 100)))))]
  (println "step 2 ok" (count b) (sum-of b)))
(let [c (thread-join (thread-future (fn [] (build 1 40))))]
  (println "step 3 ok" (count c) "bad=" (bad-of c 1 40)))
(let [d (thread-join (thread-future (fn [] (build 1 3000))))]
  (println "step 4 ok" (count d) "bad=" (bad-of d 1 3000)))
(let [o (atom nil)
      j (thread-join (thread-future (fn [] (reset! o (build 1 3000)) nil)))
      e @o]
  (println "step 5 ok" (count e) "bad=" (bad-of e 1 3000)))
