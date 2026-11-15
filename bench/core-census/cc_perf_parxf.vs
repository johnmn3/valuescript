;; CC-PERF-PARXF — `par-xf-apply` scaling benchmark.
;;
;; Metric: wall time for `(par-xf-apply (comp (map inc) (filter odd?)) (range 1e6))`
;;   with 1/2/4 workers vs the sequential `(sequence …)` equivalent.
;; Baseline: "before" = absent (SIG-UNRESOLVED, verified 2026-10-11).
;; Target: ≥ 2.5× speedup at 4 workers on j.slaa.us for CPU-bound transducers; never
;;   slower than 1.2× serial for trivial ones (chunking overhead bound).
;; Method: 3 runs, median, ratios.
;;
;; BEFORE (2026-10-11): par-xf-apply is SIG-UNRESOLVED. This harness runs TODAY and
;;   measures the sequential equivalent — the denominator of the future speedup ratio.
;;   AFTER: replace the `seq-apply` call in `bench` with
;;   (par-xf-apply (comp (map inc) (filter odd?)) (range 1000000)) once it lands.
(ns cc-perf-parxf)

(defn now-ms [] (/ (System/nanoTime) 1000000.0))

(defn median [xs]
  (let [s (sort xs)] (nth s (quot (count s) 2))))

;; NOTE: 1e5 elements, not 1e6 — a 1e6-element vector plus its transduced output
;;   exhausts the default slab ("no memory left in the slab, building a vector").
;;   Scale the "after" run identically so the ratio is comparable.
(def xf (comp (map inc) (filter odd?)))
(def input (vec (range 100000)))

(defn seq-apply []
  (into [] (sequence xf input)))

(defn bench [label f]
  (let [times (for [_ (range 3)]
                (let [t0 (now-ms) v (f) t1 (now-ms)] [(- t1 t0) v]))
        med (median (map first times))
        v (second (first times))]
    (println (str label ": " med " ms (median of 3); checksum " (reduce + v)))
    med))

(defn -main []
  (println "input: 1e5 elems; xf = (comp (map inc) (filter odd?))")
  (bench "BEFORE sequential sequence/into" seq-apply)
  ;; AFTER (unfence when par-xf-apply lands; run at pool sizes 1/2/4):
  ;; (bench "AFTER par-xf-apply" (fn [] (par-xf-apply xf input)))
  )

(-main)
