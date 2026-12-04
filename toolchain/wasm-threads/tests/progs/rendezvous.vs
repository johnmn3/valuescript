(ns rendezvous
  "L13 C12 (mesh): `>!!` / `<!!` rendezvous across threads. A worker puts 1..100 with `>!!`; main takes 100 values
   with `<!!`; the sum is 5050. VSv1: runtime.js :6040-6140. Expected: sum= 5050. The top level runs on main only:
   a worker's init replay would park `<!!` on a slotless future and throw (transform.py: a throw in the replay fails
   the run)."
  (:require [vs.thread :refer [worker-id]]))
(when (zero? (worker-id))
  (let [s (stream)
        w (future (doseq [i (range 1 101)] (>!! s i)) :put-done)
        total (loop [k 0 acc 0] (if (< k 100) (recur (inc k) (+ acc (<!! s))) acc))]
    (println "sum=" total (deref w))))
