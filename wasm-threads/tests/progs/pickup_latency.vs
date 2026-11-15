(ns pickup-latency
  "L05 C1: a posted task starts within one wake, not one ring revolution. One task is posted to an idle worker 100
   times; each sample is the ROUND TRIP on main's own clock (submit, the worker picks it up and runs it, main's join
   returns), an upper bound of the submit-to-start time. One clock: every thread has its own WASI context, and a
   context's monotonic clock counts from the context's creation (MEASURED 2026-10-13 under wasmtime 45: a worker's
   nanoTime minus main's read 7.6 ms at minimum), so a time taken on one thread and compared with another's is skew,
   not latency. Before this work a worker advanced to its next slot only after a 100 ms bounded wait, so a task posted
   behind it waited out a ring walk (a one-future program ran ~100 s). Prints the median and the 90th percentile in
   microseconds; the harness judges the median <= 5000 us on a quiet box."
  (:require [vs.thread :refer [thread-future thread-join]]))
(let [samples (vec (for [_ (range 100)]
                     (let [t0 (System/nanoTime)]
                       (thread-join (thread-future (fn [] 1)))
                       (- (System/nanoTime) t0))))
      sorted (vec (sort samples))]
  (println "pickup-us=" (long (/ (nth sorted 50) 1000)) "p90-us=" (long (/ (nth sorted 90) 1000))))
