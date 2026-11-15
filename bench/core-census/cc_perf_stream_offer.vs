;; CC-PERF-STREAM-OFFER — `offer!` fast-path latency.
;;
;; Metric: ns/op for `offer!` with a parked reader vs with no reader (should not park).
;; Baseline: "before" = absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: parked-reader handoff ≤ 2× the <!!-parked wakeup cost; no-reader case
;;   allocates nothing and returns in constant time.
;; Method: 3 runs, median, ratios.
;;
;; BEFORE (2026-10-11): `stream`, `offer!`, `<!!` are SIG-UNRESOLVED — this harness
;;   does not compile yet. Run with `vs run` once the stream builtins land.
(ns cc-perf-stream-offer)

(defn now-ns [] (System/nanoTime))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

(defn bench-ns [label iters f]
  (let [times (for [_ (range 3)]
                (let [t0 (now-ns) _ (f) t1 (now-ns)] (/ (- t1 t0) (double iters))))
        med (median times)]
    (println (str label ": " (long med) " ns/op (median of 3)"))))

(defn -main []
  ;; no reader parked: must not park, constant time
  (bench-ns "offer! no reader" 1000000
            (fn [] (let [s (stream)] (dotimes [_ 1000000] (offer! s 1)))))
  ;; reader parked: the handoff path
  (bench-ns "offer! parked reader" 100000
            (fn []
              (dotimes [_ 100000]
                (let [s (stream)
                      rf (future (<!! s))]
                  (Thread/sleep 1) ; let the reader park (dominates; see note)
                  (offer! s 2)
                  @rf)))))
;; NOTE: the parked-reader loop above includes a 1ms park settle per iteration; the
;;   "after" run should replace it with a pre-parked-reader pool to isolate offer!
;;   cost from the sleep. The no-reader loop is the allocation-free fast path probe.

(-main)
