;; CC-PERF-WAITANY-LAT — `wait-any` wakeup latency.
;;
;; Metric: time from member resolve to waiter return, worker-to-worker, 1k iterations.
;; Baseline: "before" = absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: ≤ 2× one Atomics.notify+wakeup round-trip on j.slaa.us; no per-member linear
;;   scan cost visible at 100 members (signal-slot design).
;; Method: 3 runs, median, ratios.
;;
;; BEFORE (2026-10-11): `waitable-set`, `wait-any` are SIG-UNRESOLVED — this harness
;;   does not compile yet. Run with `vs run` once the waitable-set builtins land.
(ns cc-perf-waitany-lat)

(defn now-ns [] (System/nanoTime))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

(defn -main []
  (let [times
        (for [_ (range 3)]
          (let [t0 (now-ns)]
            (dotimes [_ 1000]
              ;; member settles after ~1ms on worker A; waiter parks on worker B
              (let [m (future (Thread/sleep 1) :v)
                    ws (waitable-set [m])
                    w (future (wait-any ws))]
                @w))
            (/ (- (now-ns) t0) 1000.0)))]
    (println (str "wait-any wakeup latency: " (long (median times))
                  " ns/op (median of 3 × 1000 iterations)"))))

(-main)
