;; CC-PERF-PCALLS-SCALE — `thread-pcalls` scaling.
;;
;; Metric: wall time for `(thread-pcalls f ×400)` with pool sizes 1/2/4.
;; Baseline: "before" = absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: near-linear speedup 1→4 workers for CPU-bound fns; no worse than 1.5× serial
;;   for trivial fns (dispatch overhead bound).
;; Method: 3 runs, median, ratios.
;;
;; BEFORE (2026-10-11): `thread-configure-pool`, `thread-pcalls`, `thread-shutdown` are
;;   SIG-UNRESOLVED — this harness does not compile yet. Run with `vs run` once the
;;   pool builtins land.
(ns cc-perf-pcalls-scale)

(defn now-ms [] (/ (System/nanoTime) 1000000.0))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

(defn bench [label f]
  (let [times (for [_ (range 3)] (let [t0 (now-ms) _ (f) t1 (now-ms)] (- t1 t0)))]
    (println (str label ": " (median times) " ms (median of 3)"))))

(defn cpu-work []
  ;; CPU-bound: enough work to dominate dispatch overhead
  (reduce + (map (fn [x] (* x x)) (range 1000))))

(defn -main []
  (doseq [n [1 2 4]]
    (thread-configure-pool {:threads (vec (repeatedly n (fn [] "w")))})
    (bench (str "400 × thread-pcalls, pool=" n ", cpu-bound")
           (fn [] (apply thread-pcalls (repeat 400 cpu-work))))
    (thread-shutdown))
  ;; trivial-fn dispatch-overhead bound (pool=4 vs serial pcalls)
  (thread-configure-pool {:threads ["w1" "w2" "w3" "w4"]})
  (bench "400 × thread-pcalls, pool=4, trivial fn"
         (fn [] (apply thread-pcalls (repeat 400 (fn [] 1)))))
  (thread-shutdown))

(-main)
