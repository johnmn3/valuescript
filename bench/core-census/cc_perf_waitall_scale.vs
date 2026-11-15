;; CC-PERF-WAITALL-SCALE — `wait-all` with growing member count.
;;
;; Metric: wall time for `wait-all` over N members (N = 10/100/1000), all settled before
;;   the call (fast path) and settling concurrently (slow path).
;; Baseline: "before" = absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: fast path O(N); slow path shows no worse than O(N) signal traffic — one bump
;;   per resolve, not per waiter per resolve.
;; Method: 3 runs, median, ratios.
;;
;; BEFORE (2026-10-11): `waitable-set`, `wait-all` are SIG-UNRESOLVED — this harness
;;   does not compile yet. Run with `vs run` once the waitable-set builtins land.
(ns cc-perf-waitall-scale)

(defn now-ms [] (/ (System/nanoTime) 1000000.0))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

(defn bench [label f]
  (let [times (for [_ (range 3)] (let [t0 (now-ms) _ (f) t1 (now-ms)] (- t1 t0)))]
    (println (str label ": " (median times) " ms (median of 3)"))))

(defn -main []
  (doseq [n [10 100 1000]]
    ;; fast path: all settled before the call
    (bench (str "wait-all fast path N=" n)
           (fn [] (let [ms (vec (repeatedly n (fn [] (future :v))))]
                    (Thread/sleep 50) ; let them settle
                    (wait-all (waitable-set ms)))))
    ;; slow path: settling concurrently while waiting
    (bench (str "wait-all slow path N=" n)
           (fn [] (let [ms (vec (map (fn [i] (future (Thread/sleep i) i)) (range n)))]
                    (wait-all (waitable-set ms)))))))

(-main)
