;; CC-PERF-MEM-NARROW — narrow op throughput vs wide ops.
;;
;; Metric: ops/sec for 1M `wasm-memory-write-u8`+`read-u8` pairs vs 1M
;;   `write-u32`+`read-u32` pairs on the same memory.
;; Baseline: "before" = absent (SIG-UNRESOLVED for the narrow names, verified 2026-10-11).
;; Target: narrow scalar ops within 1.5× of the surviving wide scalar ops (same DataView
;;   path, no per-op allocation).
;; Method: 3 runs, median, ratios.
;;
;; BEFORE (2026-10-11): the narrow ops are SIG-UNRESOLVED — this harness does not
;;   compile yet. The wide ops resolve in user code today, but there is no safe
;;   user-level scratch region to benchmark them against (the first 64KiB is runtime
;;   metadata; past it is slab-managed) — so no wide-op "before" is recorded here.
;;   The "after" run measures both halves. F-WASM-MEM: coordinate the memory fixture
;;   with the host-interop plan (do not duplicate).
(ns cc-perf-mem-narrow)

(def mem nil) ; F-WASM-MEM placeholder

(defn now-ms [] (/ (System/nanoTime) 1000000.0))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

(defn bench [label iters f]
  (let [times (for [_ (range 3)]
                (let [t0 (now-ms) _ (f) t1 (now-ms)] (- t1 t0)))
        med (median times)]
    (println (str label ": " iters " pairs in " med " ms (median of 3) → "
                  (long (/ (* iters 1000.0) med)) " pairs/sec"))))

(defn -main []
  (bench "narrow u8 write+read" 1000000
         (fn [] (dotimes [i 1000000]
                  (wasm-memory-write-u8 mem 0 (mod i 256))
                  (wasm-memory-read-u8 mem 0))))
  (bench "wide u32 write+read" 1000000
         (fn [] (dotimes [i 1000000]
                  (wasm-memory-write-u32 mem 0 i)
                  (wasm-memory-read-u32 mem 0)))))

(-main)
