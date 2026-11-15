;; Act 8 (V10, D8-1 U2) — the mesh leg of vs/test/vs/atom_meta_concurrent_test.vs.
(ns a8-v10-atom-meta-contention
  "V10: W=2 workers × 2,000 (alter-meta! a assoc k i) on ONE atom, distinct keys; the final meta has 4,000 keys."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def a (atom 0))
(defn a8-meta-run [base]
  (fn [] (loop [i 0] (if (< i 2000) (do (alter-meta! a assoc (+ base i) i) (recur (inc i))) :done))))
(let [fs [(thread-future (a8-meta-run 0)) (thread-future (a8-meta-run 100000))]
      rs (mapv thread-join fs)]
  (when (= rs [:done :done])
    (let [n (count (meta a))]
      (println "keys=" n "want= 4000" (if (= n 4000) "V10-OK" "V10-RED")))))
