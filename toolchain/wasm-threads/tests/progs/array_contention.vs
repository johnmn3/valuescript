(ns array-contention
  "L09 C11 (constraint 5, mesh leg): every read of an eventually-linear array sees exactly one version.
   A 1,000-element array starts all 0; ONE writer sweeps it in index order, (aset a i (inc round)), for 100 rounds, and
   wakes the parked relinearizations at the end of every round (so versions swap between persistent and linear while
   readers run); FOUR readers aclone the array in a loop until the writer is done and check each clone: any one version
   reads round+1 on a prefix and round on the rest, so a clone is a non-increasing sequence whose values differ by at
   most one -- a read that mixed two versions (an element of a later write beside an earlier index) breaks it. Prints
   `array-contention: PASS clones= <n>` for zero violations, `FAIL violations= <v> clones= <n>` otherwise; a trap is the
   harness's CRASH. argv: none (the harness passes --workers 5).
   NOTE: replay-safe -- during worker init replay every join returns the dummy 0; the (vector? ...) guard skips the
   verification on the dummy (c4_cross_thread.vs)."
  (:require [vs.thread :refer [thread-future thread-join]]))

(def n 1000)
(def rounds 100)
(def a (apply array (repeat n 0)))
(def done (atom false))

(defn one-version? [v]
  (let [lo (reduce min v)]
    (and (every? #(<= lo % (inc lo)) v)
         (apply >= v))))

(let [writer (thread-future
              (fn []
                (dotimes [round rounds]
                  (dotimes [i n] (aset a i (inc round)))
                  (vs.core/run-parked!))
                (reset! done true)
                :writer-done))
      readers (mapv (fn [r]
                      (thread-future
                       (fn []
                         (loop [clones 0 bad 0]
                           (let [v (vec (aclone a))
                                 ok (one-version? v)]
                             (if (deref done)
                               [clones bad]
                               (recur (inc clones) (if ok bad (inc bad)))))))))
                    (range 4))
      w (thread-join writer)
      rs (mapv thread-join readers)]
  (if (and (= w :writer-done) (vector? (first rs)))
    (let [clones (reduce + (map first rs))
          bad (reduce + (map second rs))]
      (if (and (zero? bad) (pos? clones))
        (println "array-contention: PASS clones=" clones)
        (println "array-contention: FAIL violations=" bad "clones=" clones)))
    (println "array-contention: DUMMY")))
