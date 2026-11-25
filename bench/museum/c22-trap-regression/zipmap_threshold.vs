(ns museum.zipmap-threshold)
;; c22 trap regression: the zipmap trap's threshold, banked. On builder a1e26109 (main b14aafbcf9) zipmap over two
;; range-built lists passes at n=190,686 and traps (wasm unreachable, rc 134) at n=190,687, inside the kernel's
;; zipmap_o in its array-map order bookkeeping (aord_w, lim=8). Kernel defect, owner program_runtime (CP20 list).
;; Size s runs the last passing n, size m the first trapping n; the m row turns green when the kernel unit lands.
;; args: <n>

(defn run [n]
  (let [m (zipmap (range n) (range n))]
    [(count m) (get m (quot n 2))]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
