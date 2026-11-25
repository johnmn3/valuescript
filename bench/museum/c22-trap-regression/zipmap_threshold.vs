(ns museum.zipmap-threshold)
;; c22 trap regression: the zipmap trap threshold, banked 2026-11-24.
;; Verdict (SBV lane, re-derived firsthand on two boxes at main b14aafbcf9,
;; builder a1e26109): zipmap over two ranges passes at n=190,686 and traps
;; (wasm unreachable, rc=134) at n=190,687. The trap is in the kernel zipmap
;; (zipmap_o, program_runtime.vs): every trapping arm takes the aord_w
;; array-map order bookkeeping per assoc at lim=8, every passing arm lacks
;; it -- a size-dependent state across the array->hash promotion. Neither
;; VS_SBV nor VS_ZH changes it. On CP20's list as a program_runtime unit;
;; after the kernel fix this probe must pass and hash-match the JVM
;; reference like the other c22 probes.
;; args: <n>  (run at 190686 and 190687 to bracket the threshold)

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
