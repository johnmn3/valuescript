;; CC-PERF-STREAM-TPUT — rendezvous throughput benchmark.
;;
;; Metric: handoffs/sec for >!!/<!! ping-pong between two workers, 10k iterations.
;; Baseline: VSv1 JS implementation (SAB backend) — record on port; interim "before" =
;;   feature absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: within 2× of a single SAB Atomics.wait/notify round-trip per handoff; linear
;;   handoff rate as worker pairs scale 1→4 on j.slaa.us (4 cores).
;; Method: 3 runs, report median; ratios, not absolutes (shared box).
;;
;; BEFORE (2026-10-11): `stream`, `>!!`, `<!!` are SIG-UNRESOLVED — this harness does
;;   not compile yet. Run with `vs run vs/bench/core-census/cc_perf_stream_tput.vs`
;;   once the stream builtins land.
(ns cc-perf-stream-tput)

(defn now-ms [] (/ (System/nanoTime) 1000000.0))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

(defn bench [label iters f]
  (let [times (for [_ (range 3)]
                (let [t0 (now-ms) _ (f) t1 (now-ms)] (- t1 t0)))
        med (median times)]
    (println (str label ": " iters " handoffs in " med " ms (median of 3) → "
                  (long (/ (* iters 1000.0) med)) " handoffs/sec"))))

(defn -main []
  ;; one ping-pong pair
  (bench "1 pair ping-pong" 10000
         (fn []
           (let [s (stream)]
             (dotimes [_ 10000]
               (let [rf (future (<!! s))]
                 (>!! s 42)
                 @rf)))))
  ;; 1→4 pairs scaling
  (doseq [pairs [1 2 4]]
    (bench (str pairs " pairs") (* 10000 pairs)
           (fn []
             (let [streams (vec (repeatedly pairs stream))]
               (dotimes [_ 10000]
                 (let [rfs (mapv (fn [s] (future (<!! s))) streams)]
                   (doseq [s streams] (>!! s 42))
                   (doseq [rf rfs] @rf))))))))

(-main)
