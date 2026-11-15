(ns l09-cc-stream-07
  "L09 CC-STREAM-07 (mesh leg of test/core-census/cc_stream_07_test.vs, all cross-thread: it lives in
   test-xfail/core-census): one worker writes (>!! s :ping), another reads (<!! s) and receives :ping; then 4 writer
   futures x 250 handoffs against one reader future on one stream deliver 1000/1000 values, each exactly once, inside a
   30 s watchdog. Prints `cc-stream-07: PASS` or `cc-stream-07: FAIL <labels>`. Run with --workers 5 (one reader
   and four writers parked at once)."
  (:require [vs.thread :refer [worker-id]]))

(defn watch
  "Run (thunk) in a future; its value, or ::tripped if ms elapse first. The wait is `deref` with a timeout: polling an atom in
  a loop reads the atom once per form (the held-snapshot rule, master plan section 8), so a loop could not see a worker's write."
  [ms thunk]
  (deref (future (thunk)) ms ::tripped))

(when (zero? (worker-id))
  (let [bad (atom [])
        chk (fn [label ok] (when-not ok (reset! bad (conj @bad label))))]
    (let [s (stream)
          rb (future (<!! s))
          _ (future (>!! s :ping))
          v (watch 30000 (fn [] @rb))]
      (chk "pair-no-missed-wakeup" (not= ::tripped v))
      (chk "pair-ping" (= :ping v)))
    (let [s (stream)
          n 1000
          reader (future (doall (repeatedly n (fn [] (<!! s)))))
          _writers (doall (for [w (range 4)]
                            (future (doseq [i (range 250)]
                                      (>!! s (+ (* w 250) i))))))
          got (watch 30000 (fn [] @reader))]
      (chk "fan-in-no-missed-wakeup" (not= ::tripped got))
      (when (not= ::tripped got)
        (chk "fan-in-count" (= n (count got)))
        (chk "fan-in-exactly-once" (= (set (range n)) (set got)))))
    (println "cc-stream-07:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))
