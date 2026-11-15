;; T1.3 fixture (F4) — the 1M-item transducer-chain bench.
;; (defn bench [] (reduce + (filter odd? (map #(* % %) (range 1000000)))))
;; Run under `vs run` (3x, median wall time) by vs/test/reader-analyzer/run.
;; Prints the sum (deterministic; the runner checks it is stable across runs);
;; the runner reports the median wall time against the VSv1 fused baseline
;; (docs/auto-par-fuse/README.md: 1M rows ~381 s serial -> ~27 s fused+parallel).
;; Runnable today: measures the serial "before" number; re-run after the fix.
(defn bench [] (reduce + (filter odd? (map #(* % %) (range 1000000)))))
(println (bench))
