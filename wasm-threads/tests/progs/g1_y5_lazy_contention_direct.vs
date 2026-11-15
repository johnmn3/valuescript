(ns g1-y5-lazy-contention-direct
  "G1 Y5 (lazy seq), the mesh leg of vs/test/vs/lazy_atom_test.vs: W = 2 workers force the SAME K lazy seqs, in the same
   order, lined up by a start gate (an atom both count into), so a carrier's realization is raced whenever the two are
   neck and neck. Each carrier's thunk has a visible side effect: it swap!s a shared counter and answers a one-element
   list of the counter's new value, so every run of a thunk answers a value no other run answers. Realize-once means:
   the counter ends at exactly K (each thunk ran once), and the two workers and main read the same value from every
   carrier (one value published). A realization that reads its realized flag, runs the thunk, then stores value and
   flag (core.vs lazy-realize, program_runtime.vs $cv_lzhead: plain stores, `A linked program runs on one thread`) lets
   two workers both run the thunk and read different values. Spawned and joined DIRECTLY (f0 / f1 let-bound, each
   joined by name: g1_y1_var_contention_direct.vs's shape, D1-18); the carriers, the counter and the gate are made in
   main's let and reach the tasks through their closures (g1_y2a_read_direct.vs). Replay-safe: the joins are checked
   before the print. Prints `runs= <n> agree= <n> expected= K`."
  (:require [vs.thread :refer [thread-future thread-join]]))
(def k 3000)
(defn mk-seqs [runs]
  (vec (map (fn [i] (lazy-seq (cons (swap! runs inc) nil))) (range k))))
(defn spin [gate w]
  (loop [s 0] (if (and (< @gate w) (< s 100000000)) (recur (inc s)) s)))
(defn force-all [seqs gate w]
  (swap! gate inc)
  (spin gate w)
  (loop [r 0 out []]
    (if (< r k)
      (recur (inc r) (conj out (first (nth seqs r))))
      out)))
(let [w 2
      runs (atom 0)
      gate (atom 0)
      seqs (mk-seqs runs)
      f0 (thread-future (fn [] (force-all seqs gate w)))
      f1 (thread-future (fn [] (force-all seqs gate w)))
      j0 (thread-join f0)
      j1 (thread-join f1)]
  (when (and (vector? j0) (vector? j1))
    (let [mine (mapv first seqs)
          agree (count (filter (fn [r] (= (nth j0 r) (nth j1 r) (nth mine r))) (range k)))]
      (println "runs=" @runs "agree=" agree "expected=" k))))
