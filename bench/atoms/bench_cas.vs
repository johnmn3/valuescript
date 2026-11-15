(ns atoms.bench-cas
  "ATOM-P1 benchmark: nanoseconds per uncontended atom CAS attempt.

   Each (reset! a i) is one kwrite (program_runtime.vs:14849) -> one
   atom_cas attempt (atom.vs), uncontended so exactly one extcid_bytes_equal
   over equal 256-B images (atom.vs:227-239, the scalar loop this gap is
   about), plus the two class-6 staging blocks per attempt
   (program_runtime.vs:14880-14882). The per-op time therefore bounds the
   per-attempt cost of every linked-program swap!/reset!.

   A direct extcid_bytes_equal micro-benchmark is not possible from .vs:
   it is a private (wasm/defn-) kernel fn with no js/kr export. This
   program measures the closest observable: the full uncontended write.

   Run:  vs run vs/bench/atoms/bench_cas.vs   (from the vs/ directory)
   Or:   vs/bench/atoms/run                   (3x, median; the 'before' number)
   Metric: ns per reset! (one CAS attempt). Report the median of 3 runs;
   on the shared 4-core box report ratios, not absolutes.")

(def N 200000)

(defn bench-reset-ns-per-op []
  (let [a (atom 0)]
    (dotimes [_ 1000] (reset! a 1))          ;; warmup
    (let [t0 (System/nanoTime)]
      (dotimes [i N] (reset! a i))
      (let [t1 (System/nanoTime)]
        (/ (double (- t1 t0)) N)))))

(println (str "BENCH-ATOM-CAS reset-ns-per-op=" (bench-reset-ns-per-op)))
