;; collections-bench-harness — shared timing harness for the subsystem benchmark
;; files (docs/test-plans/collections-test-plan.md §6, "collections-bench-harness";
;; other subsystem plans may reference it).
;;
;; Benchmarks report RATIOS, not absolutes: j.slaa.us is a shared 4-core box, so
;; every benchmark measures its subject against an O(n) control on the same box in
;; the same run and reports R = subject / control.
(ns collections-bench-harness)

(defn bench-median-ms
  "Runs (thunk) `runs` times (default 3), timing each run with System/nanoTime
   (WASI clock_time_get, monotonic). Returns the median elapsed milliseconds.
   The thunk's own return value is discarded; the thunk must do side-effecting
   or accumulating work (e.g. (doall (seq m))) so the work is not eliminated."
  ([thunk] (bench-median-ms 3 thunk))
  ([runs thunk]
   (let [times (atom [])]
     (dotimes [_ runs]
       (let [t0 (System/nanoTime)]
         (thunk)
         (swap! times conj (/ (- (System/nanoTime) t0) 1000000.0))))
     (nth (sort @times) (quot runs 2)))))

(defn ratio-report
  "Prints `label: a ms / b ms = r` (a, b in milliseconds) and returns r."
  [label a b]
  (let [r (/ (double a) (double b))]
    (println (str label ": " a " ms / " b " ms = " r))
    r))
