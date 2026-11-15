;; CC-PERF-AUTO-FUSE — `auto>>` fusion vs manual `sequence`.
;;
;; Metric: wall time + allocations for
;;   `(auto>> (range 1e6) (map inc) (filter odd?) (reduce +))`
;;   vs the hand-fused `(reduce + (sequence (comp (map inc) (filter odd?)) (range 1e6)))`.
;; Baseline: "before" = absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: within 1.1× of the hand-fused form (the macro must not pessimize);
;;   allocations equal (no intermediate collections).
;; Method: 3 runs, median, ratios; allocation count via the start/stop-alloc-tracking
;;   pair (CC-REN-05/06) once qualified names are usable in test code.
;;
;; BEFORE (2026-10-11): auto>> is SIG-UNRESOLVED. This harness runs TODAY and measures
;;   the hand-fused form — the "after" macro must land within 1.1× of this.
;;   AFTER: unfence the auto>> call below and compare (value must equal the checksum).
(ns cc-perf-auto-fuse)

(defn now-ms [] (/ (System/nanoTime) 1000000.0))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

;; NOTE: 1e5 elements, not 1e6 — see cc_perf_parxf.vs (slab exhaustion at 1e6).
(def n 100000)

(defn hand-fused []
  (reduce + (sequence (comp (map inc) (filter odd?)) (range n))))

(defn bench [label f]
  (let [times (for [_ (range 3)]
                (let [t0 (now-ms) v (f) t1 (now-ms)] [(- t1 t0) v]))
        med (median (map first times))]
    (println (str label ": " med " ms (median of 3); checksum " (second (first times))))
    med))

(defn -main []
  (println "hand-fused: (reduce + (sequence (comp (map inc) (filter odd?)) (range 1e5)))")
  (bench "BEFORE hand-fused" hand-fused)
  ;; AFTER (unfence when auto>> lands):
  ;; (bench "AFTER auto>>" (fn [] (auto>> (range n) (map inc) (filter odd?) (reduce +))))
  )

(-main)
