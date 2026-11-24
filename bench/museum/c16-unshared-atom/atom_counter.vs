(ns museum.atom-counter)
;; c16 swap! on an unshared atom: a counter atom created inside the fn, swap!ped n times, dereferenced once. No
;; other thread or closure ever sees it, so it is a local variable in disguise.
;; args: <n>

(defn run [n]
  (let [total (atom 0) odd (atom 0)]
    (doseq [i (range n)]
      (swap! total + (mod (* i 7919) 1000))
      (when (odd? i) (swap! odd inc)))
    [@total @odd]))

(defn measure [f]
  (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)]
    [r (reduce + (map :allocs (vs.core/stop-alloc-tracking))) (- t1 t0)]))

(let [n (parse-long (first *command-line-args*))
      [r allocs ns] (measure #(run n))]
  (println (pr-str r))
  (println "#museum units" n "allocs" allocs "ns" ns))
