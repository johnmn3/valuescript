;; CC-PERF-POOL-REUSE — pooled dispatch vs spawn-per-task.
;;
;; Metric: wall time for 100 `thread-pcalls` of a trivial fn on a 4-worker pool vs 100
;;   individual `spawn`+join round-trips.
;; Baseline: "before" = absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: pooled dispatch ≥ 5× faster than spawn-per-task (no per-task worker
;;   bootstrap); pool configure cost amortized after ~10 dispatches.
;; Method: 3 runs, median, ratios on j.slaa.us.
;;
;; BEFORE (2026-10-11): `thread-configure-pool`, `thread-pcalls` are SIG-UNRESOLVED —
;;   this harness does not compile yet. Run with `vs run` once the pool builtins land.
;;   (`spawn` here means the threads-plan pool primitive; coordinate the exact spelling
;;   with that plan if it differs.)
(ns cc-perf-pool-reuse)

(defn now-ms [] (/ (System/nanoTime) 1000000.0))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

(defn bench [label f]
  (let [times (for [_ (range 3)] (let [t0 (now-ms) _ (f) t1 (now-ms)] (- t1 t0)))]
    (println (str label ": " (median times) " ms (median of 3)"))))

(defn -main []
  (let [work (fn [] (+ 1 2 3))]
    (thread-configure-pool {:threads ["w1" "w2" "w3" "w4"]})
    (bench "100 × thread-pcalls (4-worker pool, trivial fn)"
           (fn [] (dotimes [_ 100] (thread-pcalls work))))
    (bench "100 × spawn+join round-trips (per-task worker bootstrap)"
           (fn [] (dotimes [_ 100] @(spawn work))))
    (thread-shutdown)))

(-main)
